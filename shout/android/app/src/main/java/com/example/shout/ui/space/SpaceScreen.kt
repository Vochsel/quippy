package com.example.shout.ui.space

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import com.example.shout.AppContainer
import com.example.shout.data.GroupLive
import com.example.shout.data.Space
import com.example.shout.ui.LocalContainer
import com.example.shout.ui.builder.BuilderSheet
import com.example.shout.ui.chat.ChatBottom
import com.example.shout.ui.chat.ChatEffects
import com.example.shout.ui.chat.ChatTranscript
import com.example.shout.ui.chat.ChatViewModel
import com.example.shout.ui.chat.FullChat
import com.example.shout.ui.chat.agentBusyText
import com.example.shout.ui.chat.previewText
import com.example.shout.ui.components.ErrorBanner
import com.example.shout.ui.components.LocalToaster
import com.example.shout.ui.components.ShoutCard
import com.example.shout.ui.components.ShoutTextField
import com.example.shout.ui.group.connectionLabel
import com.example.shout.ui.group.isUnread
import com.example.shout.ui.theme.Tokens
import com.example.shout.util.Haptics
import com.example.shout.util.Share
import com.example.shout.util.toolIconEmoji
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

data class ViewState(
    val url: String? = null,
    val expiresAt: Long = 0,
    val error: String? = null,
    val serial: Int = 0,
)

/** The pinned page's view URL (`POST …/spaces/:sid/view`), refetched on app version / theme change. */
class SpaceViewModel(private val c: AppContainer, val gid: String, val sid: String) : ViewModel() {
    val view = MutableStateFlow(ViewState())
    private var lastKey: String? = null

    fun load(theme: String, inset: Int, version: Long, force: Boolean = false) {
        val key = "$theme/$inset/$version"
        if (!force && key == lastKey && view.value.error == null) return
        lastKey = key
        viewModelScope.launch {
            runCatching { c.api.view(gid, sid, theme, inset) }
                .onSuccess { r -> view.update { ViewState(r.url, r.expiresAt, null, it.serial + 1) } }
                .onFailure { e -> view.update { it.copy(error = e.message ?: "Couldn't open the page") } }
        }
    }

    fun expired(now: Long = System.currentTimeMillis()) = view.value.expiresAt in 1..now
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SpaceScreen(
    gid: String,
    sid: String,
    onBack: () -> Unit,
    onOpenSpace: (String) -> Unit,
    onAgent: () -> Unit,
    onOpenMedia: (String, String) -> Unit,
) {
    val c = LocalContainer.current
    val vm: ChatViewModel = viewModel(key = "chat-$gid-$sid") { ChatViewModel(c, gid, sid) }
    val svm: SpaceViewModel = viewModel(key = "space-$gid-$sid") { SpaceViewModel(c, gid, sid) }
    val live by vm.live.collectAsStateWithLifecycle()
    val session by c.session.session.collectAsStateWithLifecycle()
    val space = live.space(sid)
    val muted = session?.mutedSpaces?.contains(sid) == true
    val scope = rememberCoroutineScope()
    val toaster = LocalToaster.current
    val ctx = LocalContext.current
    val view = LocalView.current
    val dark = isSystemInDarkTheme()
    val theme = if (dark) "dark" else "light"

    var menu by remember { mutableStateOf(false) }
    var showInfo by remember { mutableStateOf(false) }
    var showRename by remember { mutableStateOf(false) }
    var showBuilder by remember { mutableStateOf(false) }
    var showSource by remember { mutableStateOf(false) }
    val sheet = remember { ChatSheetState(Detent.Peek) }

    Scaffold(
        containerColor = Tokens.bg,
        topBar = {
            CenterAlignedTopAppBar(
                colors = TopAppBarDefaults.centerAlignedTopAppBarColors(containerColor = Tokens.bg),
                navigationIcon = {
                    IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Tokens.text) }
                },
                title = {
                    Column(
                        Modifier.clip(RoundedCornerShape(12.dp)).clickable { showInfo = true }.padding(horizontal = 8.dp, vertical = 2.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Text(
                            space?.let { "${it.emoji} ${it.name}" } ?: "…",
                            style = MaterialTheme.typography.titleMedium, color = Tokens.text, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        )
                        val sub = connectionLabel(live) ?: listOfNotNull(
                            live.group?.name,
                            if (muted) "muted" else null,
                        ).joinToString(" · ").ifBlank { null }
                        sub?.let { Text(it, style = MaterialTheme.typography.labelSmall, color = Tokens.muted) }
                    }
                },
                actions = {
                    Box {
                        IconButton(onClick = { menu = true }) { Icon(Icons.Filled.MoreVert, "More", tint = Tokens.text) }
                        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                            DropdownMenuItem(
                                text = { Text(if (space?.app != null) "Change this app ✦" else "Add an app ✦") },
                                onClick = { menu = false; showBuilder = true },
                            )
                            if (space?.app != null) DropdownMenuItem(text = { Text("Open in browser") }, onClick = {
                                menu = false
                                scope.launch {
                                    runCatching { c.api.view(gid, sid, theme, 0) }
                                        .onSuccess { Share.openBrowser(ctx, it.url) }
                                        .onFailure { toaster.show(it.message ?: "Couldn't open", error = true) }
                                }
                            })
                            DropdownMenuItem(text = { Text("Use with an agent") }, onClick = { menu = false; onAgent() })
                            DropdownMenuItem(text = { Text(if (muted) "Unmute" else "Mute") }, onClick = {
                                menu = false
                                scope.launch {
                                    val next = !muted
                                    c.session.setMuted(sid, next)
                                    // Also tell the server so pushes stop; older servers only get the local mute.
                                    val server = runCatching { c.api.mute(gid, sid, next) }.isSuccess
                                    toaster.show(if (!next) "🔔 Unmuted" else if (server) "🔕 Muted" else "🔕 Muted on this phone")
                                }
                            })
                            DropdownMenuItem(text = { Text("Rename") }, onClick = { menu = false; showRename = true })
                        }
                    }
                },
            )
        },
    ) { pad ->
        Box(Modifier.fillMaxSize().padding(top = pad.calculateTopPadding())) {
            when {
                space == null && !live.loaded -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    if (live.error != null) ErrorBanner(live.error!!, Modifier.padding(24.dp)) else CircularProgressIndicator(color = Tokens.accent)
                }
                space == null -> Box(Modifier.fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
                    Text("This space is gone — it may have been archived.", color = Tokens.muted)
                }
                space.app == null -> {
                    ChatEffects(vm, live)
                    FullChat(
                        vm, live,
                        onOpenMedia = { m -> onOpenMedia(m.url, if (m.isVideo) "video" else "image") },
                        onEventTap = null,
                        modifier = Modifier.fillMaxSize().navigationBarsPadding().imePadding(),
                    )
                }
                else -> {
                    ChatEffects(vm, live)
                    SpaceWithApp(space, live, vm, svm, sheet, theme, onOpenMedia)
                }
            }
        }
    }

    if (showInfo && space != null) SpaceInfoSheet(
        space = space,
        onDismiss = { showInfo = false },
        onTool = { t -> showInfo = false; Haptics.light(view); vm.runTool(sid, t) },
        onRename = { showInfo = false; showRename = true },
        onChange = { showInfo = false; showBuilder = true },
        onSource = { showInfo = false; showSource = true },
        onArchive = {
            showInfo = false
            scope.launch {
                runCatching { c.api.updateSpace(gid, sid, archived = true) }
                    .onSuccess { sp -> vm.conn.upsertSpace(sp); toaster.show("Archived ${space.name}"); onBack() }
                    .onFailure { toaster.show(it.message ?: "Couldn't archive", error = true) }
            }
        },
    )

    if (showRename && space != null) RenameDialog(space, onDismiss = { showRename = false }) { name, emoji ->
        scope.launch {
            runCatching { c.api.updateSpace(gid, sid, name = name, emoji = emoji) }
                .onSuccess { sp -> vm.conn.upsertSpace(sp); showRename = false }
                .onFailure { toaster.show(it.message ?: "Couldn't rename", error = true) }
        }
    }

    if (showSource && space != null) SourceSheet(gid, space, onDismiss = { showSource = false })

    if (showBuilder && space != null) BuilderSheet(
        gid = gid,
        groupName = live.group?.name ?: "the group",
        changeSpace = space,
        onDismiss = { showBuilder = false },
        onOpenSpace = { other -> showBuilder = false; if (other != sid) onOpenSpace(other) },
    )
}

@Composable
private fun SpaceWithApp(
    space: Space,
    live: GroupLive,
    vm: ChatViewModel,
    svm: SpaceViewModel,
    sheet: ChatSheetState,
    theme: String,
    onOpenMedia: (String, String) -> Unit,
) {
    val density = LocalDensity.current
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val vs by svm.view.collectAsStateWithLifecycle()
    val navDp = with(density) { WindowInsets.navigationBars.getBottom(density).toDp() }
    // CSS px == dp in the WebView, so the inset is the peek height in dp (plus the gesture bar it also covers).
    val inset = (PeekHeight + navDp).value.toInt()
    val version = space.app?.version ?: 0

    LaunchedEffect(version, theme, inset) { svm.load(theme, inset, version) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { if (svm.expired()) svm.load(theme, inset, version, force = true) }

    BackHandler(enabled = sheet.target != Detent.Peek) { sheet.animateTo(Detent.Peek, scope) }

    val last = live.messages[space.id]?.lastOrNull()
    val busy = agentBusyText(live.agent, space.id)
    val peekText = when {
        busy != null -> busy
        last == null -> "Chat about ${space.name}…"
        last.kind == "event" -> last.text
        last.kind == "ai" || last.isAgent -> "✦ ${live.agent?.name?.ifBlank { null } ?: "Shout"}: ${last.previewText()}"
        else -> "${live.member(last.userId)?.name ?: "Someone"}: ${last.text.ifBlank { if (last.media?.isVideo == true) "🎥 Video" else "📷 Photo" }}"
    }

    SpaceSheetScaffold(
        state = sheet,
        page = {
            PinnedPage(
                url = vs.url,
                loadSerial = vs.serial,
                onHaptic = { style -> com.example.shout.util.Haptics.perform(view, style) },
                onOpenChat = { if (sheet.target == Detent.Peek) sheet.animateTo(Detent.Half, scope) },
                modifier = Modifier.fillMaxSize(),
                error = vs.error,
                onRetry = { svm.load(theme, inset, version, force = true) },
            )
        },
        peekLine = { PeekLine(peekText, isUnread(space, live)) },
        header = {
            val n = live.online.size
            SheetHeader("Chat · ${space.name}" + if (n > 1) " · $n online" else "", sheet)
        },
        transcript = { m ->
            ChatTranscript(
                vm, live,
                onOpenMedia = { md -> onOpenMedia(md.url, if (md.isVideo) "video" else "image") },
                onEventTap = null,
                modifier = m,
            )
        },
        bottom = {
            ChatBottom(
                vm, live,
                onNeedsRoom = { if (sheet.target == Detent.Peek) sheet.animateTo(Detent.Half, scope) },
            )
        },
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SpaceInfoSheet(
    space: Space,
    onDismiss: () -> Unit,
    onTool: (com.example.shout.data.Tool) -> Unit,
    onRename: () -> Unit,
    onChange: () -> Unit,
    onSource: () -> Unit,
    onArchive: () -> Unit,
) {
    var confirmArchive by remember { mutableStateOf(false) }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = Tokens.bg) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(horizontal = 20.dp).padding(bottom = 24.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(space.emoji, fontSize = 40.sp)
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text(space.name, style = MaterialTheme.typography.headlineMedium, color = Tokens.text)
                    val app = space.app
                    Text(
                        if (app == null) "Just chat" else "${app.emoji} ${app.name} · v${app.version} · ${if (app.source == "generated") "made with ✦" else "built-in"}",
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
            }
            space.app?.description?.takeIf { it.isNotBlank() }?.let {
                Spacer(Modifier.height(12.dp))
                Text(it, style = MaterialTheme.typography.bodyMedium, color = Tokens.text)
            }
            val tools = space.app?.tools.orEmpty().filter { !it.system }
            if (tools.isNotEmpty()) {
                Spacer(Modifier.height(20.dp))
                Text("What it can do", style = MaterialTheme.typography.titleMedium, color = Tokens.text)
                Spacer(Modifier.height(8.dp))
                ShoutCard(Modifier.fillMaxWidth(), padding = PaddingValues(vertical = 4.dp)) {
                    Column {
                        tools.forEachIndexed { i, t ->
                            if (i > 0) HorizontalDivider(color = Tokens.border)
                            Row(Modifier.fillMaxWidth().clickable { onTool(t) }.padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                                Text(toolIconEmoji(t.icon), fontSize = 18.sp)
                                Spacer(Modifier.width(12.dp))
                                Column(Modifier.weight(1f)) {
                                    Text(t.displayTitle, style = MaterialTheme.typography.titleSmall, color = Tokens.text)
                                    if (t.description.isNotBlank()) Text(t.description, style = MaterialTheme.typography.bodySmall)
                                }
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(20.dp))
            ShoutCard(Modifier.fillMaxWidth(), onClick = onChange) { Text(if (space.app != null) "Change this app ✦" else "Add an app ✦", color = Tokens.accent, style = MaterialTheme.typography.titleSmall) }
            Spacer(Modifier.height(8.dp))
            if (space.app != null) {
                ShoutCard(Modifier.fillMaxWidth(), onClick = onSource) {
                    Column {
                        Text("View source", color = Tokens.text, style = MaterialTheme.typography.titleSmall)
                        Text("The app's logic and page, as the server runs them", style = MaterialTheme.typography.bodySmall)
                    }
                }
                Spacer(Modifier.height(8.dp))
            }
            ShoutCard(Modifier.fillMaxWidth(), onClick = onRename) { Text("Rename", color = Tokens.text, style = MaterialTheme.typography.titleSmall) }
            Spacer(Modifier.height(8.dp))
            ShoutCard(Modifier.fillMaxWidth(), onClick = { confirmArchive = true }) { Text("Archive space", color = Tokens.bad, style = MaterialTheme.typography.titleSmall) }
        }
    }
    if (confirmArchive) AlertDialog(
        onDismissRequest = { confirmArchive = false },
        title = { Text("Archive ${space.name}?") },
        text = { Text("It disappears from the group for everyone.") },
        confirmButton = { TextButton(onClick = { confirmArchive = false; onArchive() }) { Text("Archive", color = Tokens.bad) } },
        dismissButton = { TextButton(onClick = { confirmArchive = false }) { Text("Cancel") } },
    )
}

@Composable
private fun RenameDialog(space: Space, onDismiss: () -> Unit, onSave: (String, String) -> Unit) {
    var name by remember { mutableStateOf(space.name) }
    var emoji by remember { mutableStateOf(space.emoji) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Rename space") },
        text = {
            Column {
                ShoutTextField(emoji, { emoji = it.take(8) }, Modifier.fillMaxWidth(), label = "Emoji")
                Spacer(Modifier.height(8.dp))
                ShoutTextField(name, { name = it.take(40) }, Modifier.fillMaxWidth(), label = "Name")
            }
        },
        confirmButton = { TextButton(enabled = name.isNotBlank(), onClick = { onSave(name.trim(), emoji.trim()) }) { Text("Save") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}
