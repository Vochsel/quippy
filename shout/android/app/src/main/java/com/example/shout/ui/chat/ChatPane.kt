package com.example.shout.ui.chat

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.compose.currentStateAsState
import com.example.shout.data.GroupLive
import com.example.shout.data.Media
import com.example.shout.data.Message
import com.example.shout.data.Space
import com.example.shout.data.Tool
import com.example.shout.ui.LocalContainer
import com.example.shout.ui.actions.ActionFormSheet
import com.example.shout.ui.components.LocalToaster
import com.example.shout.util.Haptics
import com.example.shout.util.MediaUpload

/** Tools offered by `/` here: this space's, or (in the lounge) every space's, grouped by space. */
fun commandItems(live: GroupLive, sid: String): List<CommandItem> {
    val here = live.space(sid)
    val spaces = if (here == null || here.isLounge) live.rail else listOf(here)
    return spaces.flatMap { sp -> sp.app?.tools.orEmpty().filter { !it.system }.map { CommandItem(sp, it) } }
}

/** `@` suggestions: the agent first (when it's on), then the other members by name. */
fun mentionCandidates(live: GroupLive): List<MentionCandidate> {
    val out = ArrayList<MentionCandidate>()
    live.agent?.takeIf { it.enabled && it.name.isNotBlank() }?.let {
        out += MentionCandidate("agent", it.name, null, null, isAgent = true, emoji = it.emoji)
    }
    live.members.filter { it.id != live.me?.id && it.name.isNotBlank() }
        .sortedBy { it.name.lowercase() }
        .forEach { out += MentionCandidate(it.id, it.name, it.color, it.avatarUrl) }
    return out
}

/** Lounge event rows come from `ctx.announce` in some space; find which one to open. */
fun spaceForEvent(live: GroupLive, m: Message): Space? {
    m.ref?.let { ref -> live.rail.firstOrNull { it.id == ref }?.let { return it } }
    val text = m.text
    val rail = live.rail
    return rail.firstOrNull { it.name.isNotBlank() && text.contains(it.name, ignoreCase = true) }
        ?: rail.filter { it.emoji.isNotBlank() && text.startsWith(it.emoji) }.singleOrNull()
        ?: rail.filter { sp -> sp.app?.emoji?.let { it.isNotBlank() && text.startsWith(it) } == true }.singleOrNull()
}

/**
 * Side effects every chat needs: toasts + haptics for action results, the action form sheet,
 * read receipts while on screen, and notification suppression for the open space.
 */
@Composable
fun ChatEffects(vm: ChatViewModel, live: GroupLive) {
    val c = LocalContainer.current
    val ctx = LocalContext.current
    val view = LocalView.current
    val toaster = LocalToaster.current
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val resumed = lifecycle.isAtLeast(Lifecycle.State.RESUMED)

    LaunchedEffect(vm) {
        vm.events.collect { e ->
            when (e) {
                ChatEvent.Done -> { Haptics.success(view); toaster.show("✓ Done") }
                is ChatEvent.Error -> { Haptics.error(view); toaster.show(e.message, error = true) }
            }
        }
    }

    val lastSeq = live.messages[vm.sid]?.lastOrNull()?.seq
    LaunchedEffect(lastSeq, resumed, live.status) {
        if (resumed && lastSeq != null) vm.markRead()
    }

    DisposableEffect(resumed, vm.sid) {
        if (resumed) c.activeSpace.value = vm.sid
        onDispose { if (c.activeSpace.value == vm.sid) c.activeSpace.value = null }
    }

    val form by vm.form.collectAsStateWithLifecycle()
    form?.let { req ->
        ActionFormSheet(
            tool = req.tool,
            space = req.space,
            members = live.members,
            meId = live.me?.id,
            upload = { uri, progress -> MediaUpload.upload(ctx.applicationContext, c.api, vm.gid, uri, progress) },
            onSubmit = { params, done -> vm.act(req.sid, req.tool.name, params, done) },
            onDismiss = { vm.closeForm() },
        )
    }
}

/** The transcript for [vm]'s space. */
@Composable
fun ChatTranscript(
    vm: ChatViewModel,
    live: GroupLive,
    onOpenMedia: (Media) -> Unit,
    onEventTap: ((Message) -> Unit)?,
    modifier: Modifier = Modifier,
    listState: LazyListState = rememberLazyListState(),
) {
    val pending by vm.pending.collectAsStateWithLifecycle()
    val loadingOlder by vm.loadingOlder.collectAsStateWithLifecycle()
    val pressing by vm.pressing.collectAsStateWithLifecycle()
    val messages = live.messages[vm.sid].orEmpty()
    val meId = live.me?.id
    val rows = remember(messages, pending, meId) { buildRows(messages, pending, meId) }
    val typing = live.typing[vm.sid].orEmpty().keys.filter { it != meId }.map { id -> live.nameOf(id) ?: "Someone" }
    val space = live.space(vm.sid)
    MessageList(
        rows = rows,
        members = live.members,
        typingNames = typing,
        hasMore = live.hasMore[vm.sid] ?: false,
        loadingOlder = loadingOlder,
        onLoadOlder = vm::loadOlder,
        onOpenMedia = onOpenMedia,
        onEventTap = onEventTap,
        onRetry = vm::retry,
        onDiscard = vm::discard,
        modifier = modifier,
        startLabel = when {
            space == null -> "This is the start of the chat"
            space.isLounge -> "This is the start of ${live.group?.name ?: "the lounge"}"
            else -> "This is the start of ${space.emoji} ${space.name}"
        },
        listState = listState,
        meId = meId,
        agent = live.agent,
        busyLine = agentBusyText(live.agent, vm.sid),
        pressing = pressing,
        nameOf = live::displayName,
        onReact = if (meId != null) vm::react else null,
        onPress = vm::press,
    )
}

/**
 * Everything under the transcript: whisper card, `/` picker, action chips and the composer.
 * [onNeedsRoom] is called when something tall appears (whisper, picker) so a peeking sheet can rise.
 */
@Composable
fun ChatBottom(
    vm: ChatViewModel,
    live: GroupLive,
    modifier: Modifier = Modifier,
    showChips: Boolean = true,
    onNeedsRoom: () -> Unit = {},
    onComposerFocus: (() -> Unit)? = null,
) {
    val ctx = LocalContext.current
    val text by vm.text.collectAsStateWithLifecycle()
    val askMode by vm.askMode.collectAsStateWithLifecycle()
    val whisper by vm.whisper.collectAsStateWithLifecycle()
    val space = live.space(vm.sid)
    val tools: List<Tool> = space?.app?.tools.orEmpty()
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) vm.sendMedia(ctx, uri)
    }
    val showPicker = !askMode && text.startsWith("/")
    val agentName = live.agent?.name?.ifBlank { null } ?: "Shout"

    LaunchedEffect(whisper != null, showPicker) {
        if (whisper != null || showPicker) onNeedsRoom()
    }

    Column(modifier.fillMaxWidth()) {
        AnimatedVisibility(
            visible = whisper != null,
            enter = slideInVertically { it } + fadeIn(),
            exit = slideOutVertically { it } + fadeOut(),
        ) {
            whisper?.let { w ->
                WhisperCard(
                    state = w,
                    toolTitle = { name -> commandItems(live, vm.sid).firstOrNull { it.tool.name == name }?.tool?.displayTitle ?: name.replace('_', ' ') },
                    nameOf = { id -> live.member(id)?.name },
                    onShare = vm::shareWhisper,
                    onDismiss = vm::dismissWhisper,
                    agentName = agentName,
                )
            }
        }
        if (showPicker) {
            CommandPicker(
                items = commandItems(live, vm.sid),
                query = text.drop(1).substringBefore(' '),
                onPick = { item ->
                    vm.setText("")
                    vm.runTool(item.space.id, item.tool)
                },
                onClose = { vm.setText("") },
            )
        }
        if (showChips && space?.app != null) {
            ActionChips(chipTools(tools), onTool = { vm.runTool(vm.sid, it) }, modifier = Modifier.padding(top = 6.dp))
        }
        Composer(
            text = text,
            onText = vm::setText,
            askMode = askMode,
            onToggleAsk = vm::toggleAsk,
            onSend = {
                // "/name" typed in full and sent: run that tool rather than posting the text.
                val t = text.trim()
                val match = if (!askMode && t.startsWith("/")) commandItems(live, vm.sid).firstOrNull { it.tool.name == t.drop(1) } else null
                if (match != null) {
                    vm.setText("")
                    vm.runTool(match.space.id, match.tool)
                } else vm.submit()
            },
            onAttach = { picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo)) },
            placeholder = if (space?.isLounge == true) "Message ${live.group?.name ?: ""}".trim() else "Message",
            onFocus = onComposerFocus,
            mentions = mentionCandidates(live),
            onMentionsShown = onNeedsRoom,
            agentName = agentName,
        )
    }
}

/** A full-height chat: transcript + bottom bar. Used by the lounge and spaces without an app. */
@Composable
fun FullChat(
    vm: ChatViewModel,
    live: GroupLive,
    onOpenMedia: (Media) -> Unit,
    onEventTap: ((Message) -> Unit)?,
    modifier: Modifier = Modifier,
) {
    Column(modifier) {
        ChatTranscript(vm, live, onOpenMedia, onEventTap, Modifier.weight(1f).fillMaxWidth())
        ChatBottom(vm, live)
    }
}
