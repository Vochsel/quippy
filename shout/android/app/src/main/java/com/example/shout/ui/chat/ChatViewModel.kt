package com.example.shout.ui.chat

import android.content.Context
import android.net.Uri
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.example.shout.AppContainer
import com.example.shout.data.GroupConnection
import com.example.shout.data.LiveEvent
import com.example.shout.data.Media
import com.example.shout.data.Space
import com.example.shout.data.Tool
import com.example.shout.data.Whisper
import com.example.shout.util.MediaUpload
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import java.util.UUID

/** A message we've sent (or are uploading) that the server hasn't echoed back yet. */
data class PendingSend(
    val key: String,
    val text: String,
    val media: Media? = null,
    val localUri: Uri? = null,
    val isVideo: Boolean = false,
    val progress: Float? = null,
    val failed: String? = null,
    val acked: Boolean = false,
    val createdAt: Long = System.currentTimeMillis(),
)

sealed interface WhisperUi {
    val question: String

    data class Thinking(override val question: String) : WhisperUi
    data class Ready(override val question: String, val whisper: Whisper, val sharing: Boolean = false) : WhisperUi
    data class Failed(override val question: String, val error: String) : WhisperUi
}

/** Which tool's action form is open, and on which space (the lounge's `/` picker can target any space). */
data class FormRequest(val sid: String, val tool: Tool, val space: Space?)

sealed interface ChatEvent {
    data object Done : ChatEvent
    data class Error(val message: String) : ChatEvent
}

/** Chat for one space (the lounge is a space too): messages, sends, uploads, whispers, actions. */
class ChatViewModel(private val c: AppContainer, val gid: String, val sid: String) : ViewModel() {
    val conn: GroupConnection = c.hub.acquire(gid)
    val live = conn.live

    val pending = MutableStateFlow<List<PendingSend>>(emptyList())
    val whisper = MutableStateFlow<WhisperUi?>(null)
    val text = MutableStateFlow("")
    val askMode = MutableStateFlow(false)
    val form = MutableStateFlow<FormRequest?>(null)
    val loadingOlder = MutableStateFlow(false)
    /** "messageId/buttonId" of card buttons waiting for the server. */
    val pressing = MutableStateFlow<Set<String>>(emptySet())

    private val _events = MutableSharedFlow<ChatEvent>(extraBufferCapacity = 8)
    val events: SharedFlow<ChatEvent> = _events.asSharedFlow()

    private var lastTypingSent = 0L

    init {
        viewModelScope.launch {
            conn.events.collect { e ->
                if (e is LiveEvent.NewMessage && e.message.spaceId == sid && e.message.userId == live.value.me?.id) {
                    reconcile(e.message.text, e.message.media?.url)
                }
            }
        }
    }

    override fun onCleared() {
        c.hub.release(conn)
    }

    // ---- composer ----

    fun setText(t: String) {
        text.value = t
        if (t.isNotBlank() && !askMode.value && !t.startsWith("/")) {
            val now = System.currentTimeMillis()
            if (now - lastTypingSent > 3000) {
                lastTypingSent = now
                conn.sendTyping(sid)
            }
        }
    }

    fun toggleAsk() = askMode.update { !it }

    fun submit() {
        val t = text.value.trim()
        if (t.isEmpty()) return
        text.value = ""
        if (askMode.value) ask(t) else send(t)
    }

    fun send(t: String, media: Media? = null) {
        val key = "p_" + UUID.randomUUID().toString().take(8)
        pending.update { it + PendingSend(key, t, media) }
        deliver(key, t, media)
    }

    private fun deliver(key: String, t: String, media: Media?) {
        viewModelScope.launch {
            runCatching { conn.send(sid, t, media) }
                .onSuccess { msg ->
                    if (msg != null) {
                        pending.update { l -> l.filter { it.key != key } }
                    } else {
                        pending.update { l -> l.map { if (it.key == key) it.copy(acked = true) else it } }
                        // The broadcast normally lands first; this is the backstop.
                        delay(4000)
                        pending.update { l -> l.filter { it.key != key } }
                    }
                }
                .onFailure { e ->
                    pending.update { l -> l.map { if (it.key == key) it.copy(failed = e.message ?: "Not sent") else it } }
                }
        }
    }

    fun retry(key: String) {
        val p = pending.value.firstOrNull { it.key == key } ?: return
        if (p.localUri != null && p.media == null) {
            pending.update { l -> l.filter { it.key != key } }
            return
        }
        pending.update { l -> l.map { if (it.key == key) it.copy(failed = null) else it } }
        deliver(key, p.text, p.media)
    }

    fun discard(key: String) = pending.update { l -> l.filter { it.key != key } }

    private fun reconcile(t: String, mediaUrl: String?) {
        pending.update { l ->
            val idx = l.indexOfFirst { it.failed == null && it.text == t && it.media?.url == mediaUrl }
            if (idx >= 0) l.toMutableList().also { it.removeAt(idx) } else l
        }
    }

    /** Photo/video from the picker → upload → message with media. */
    fun sendMedia(context: Context, uri: Uri) {
        val key = "p_" + UUID.randomUUID().toString().take(8)
        val mime = context.contentResolver.getType(uri).orEmpty()
        pending.update { it + PendingSend(key, "", localUri = uri, isVideo = mime.startsWith("video/"), progress = 0f) }
        viewModelScope.launch {
            runCatching {
                MediaUpload.upload(context.applicationContext, c.api, gid, uri) { f ->
                    pending.update { l -> l.map { if (it.key == key) it.copy(progress = f) else it } }
                }
            }.onSuccess { media ->
                pending.update { l -> l.map { if (it.key == key) it.copy(media = media, progress = null) else it } }
                deliver(key, "", media)
            }.onFailure { e ->
                pending.update { l -> l.map { if (it.key == key) it.copy(failed = e.message ?: "Upload failed", progress = null) else it } }
            }
        }
    }

    // ---- history & reads ----

    fun loadOlder() {
        if (loadingOlder.value) return
        val l = live.value
        if (l.hasMore[sid] == false) return
        val oldest = l.messages[sid]?.firstOrNull()?.seq
        loadingOlder.value = true
        viewModelScope.launch {
            runCatching { conn.history(sid, oldest) }
            loadingOlder.value = false
        }
    }

    fun markRead() {
        val last = live.value.messages[sid]?.lastOrNull() ?: return
        conn.markRead(sid, last.seq)
    }

    // ---- reactions & card buttons (AGENT.md) ----

    /** Toggle my [emoji] on [messageId]: shown at once, then replaced by the server's copy. */
    fun react(messageId: String, emoji: String) {
        val l = live.value
        val me = l.me?.id ?: return
        val original = l.message(sid, messageId) ?: return
        val who = original.reactions[emoji].orEmpty()
        val nextWho = if (me in who) who - me else who + me
        val next = LinkedHashMap(original.reactions).apply { if (nextWho.isEmpty()) remove(emoji) else put(emoji, nextWho) }
        conn.replaceMessage(sid, original.copy(reactions = next))
        viewModelScope.launch {
            runCatching { conn.react(sid, messageId, emoji) }
                .onFailure { e ->
                    // Put back what the server last said, unless it has already sent something newer.
                    val now = live.value.message(sid, messageId)
                    if (now?.reactions == next) conn.replaceMessage(sid, now.copy(reactions = original.reactions))
                    _events.tryEmit(ChatEvent.Error(e.message ?: "Couldn't react"))
                }
        }
    }

    fun press(messageId: String, buttonId: String) {
        val key = "$messageId/$buttonId"
        if (key in pressing.value) return
        pressing.update { it + key }
        viewModelScope.launch {
            runCatching { conn.press(sid, messageId, buttonId) }
                .onFailure { e -> _events.tryEmit(ChatEvent.Error(e.message ?: "That didn't work")) }
            pressing.update { it - key }
        }
    }

    // ---- private AI ----

    fun ask(question: String) {
        whisper.value = WhisperUi.Thinking(question)
        viewModelScope.launch {
            runCatching { conn.ask(sid, question) }
                .onSuccess { w ->
                    if (whisper.value?.question == question) whisper.value = WhisperUi.Ready(question, w)
                    if (w.actions.any { it.ok }) _events.tryEmit(ChatEvent.Done)
                }
                .onFailure { e ->
                    if (whisper.value?.question == question) whisper.value = WhisperUi.Failed(question, e.message ?: "Shout couldn't answer")
                }
        }
    }

    fun shareWhisper() {
        val w = whisper.value as? WhisperUi.Ready ?: return
        whisper.value = w.copy(sharing = true)
        viewModelScope.launch {
            runCatching { conn.share(w.whisper.spaceId.ifBlank { sid }, w.whisper.id) }
                .onSuccess { whisper.value = null }
                .onFailure { e ->
                    whisper.value = w.copy(sharing = false)
                    _events.tryEmit(ChatEvent.Error(e.message ?: "Couldn't share"))
                }
        }
    }

    fun dismissWhisper() {
        whisper.value = null
    }

    // ---- actions ----

    /** A chip or `/` command was chosen: run now if it has no params, else open the form. */
    fun runTool(targetSid: String, tool: Tool) {
        val props = tool.params?.get("properties") as? JsonObject
        if (props == null || props.isEmpty()) {
            act(targetSid, tool.name, JsonObject(emptyMap())) { _ -> }
        } else {
            form.value = FormRequest(targetSid, tool, live.value.space(targetSid))
        }
    }

    fun closeForm() {
        form.value = null
    }

    /** Runs an action; [onResult] gets null on success or the server's error message. */
    fun act(targetSid: String, action: String, params: JsonElement, onResult: (String?) -> Unit) {
        viewModelScope.launch {
            runCatching { conn.act(targetSid, action, params) }
                .onSuccess {
                    _events.tryEmit(ChatEvent.Done)
                    onResult(null)
                }
                .onFailure { e ->
                    val msg = e.message ?: "That didn't work"
                    if (form.value == null) _events.tryEmit(ChatEvent.Error(msg))
                    onResult(msg)
                }
        }
    }
}
