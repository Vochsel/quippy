package com.example.shout.ui.builder

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import com.example.shout.AppContainer
import com.example.shout.data.AppRef
import com.example.shout.data.Draft
import com.example.shout.data.Space
import com.example.shout.ui.LocalContainer
import com.example.shout.ui.components.Capsule
import com.example.shout.ui.components.ErrorBanner
import com.example.shout.ui.components.PrimaryButton
import com.example.shout.ui.components.SecondaryButton
import com.example.shout.ui.components.ShoutCard
import com.example.shout.ui.components.ShoutTextField
import com.example.shout.ui.space.PinnedPage
import com.example.shout.ui.theme.Radius
import com.example.shout.ui.theme.Tokens
import com.example.shout.util.Haptics
import com.example.shout.util.toolIconEmoji
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

sealed interface BuildPhase {
    data object Pick : BuildPhase
    /** [template] is set when remixing a template (AGENT.md `POST …/drafts {prompt, templateId}`). */
    data class Building(val prompt: String, val startedAt: Long, val template: AppRef? = null) : BuildPhase
    data class Result(val draft: Draft) : BuildPhase
}

data class BuilderUi(
    val phase: BuildPhase = BuildPhase.Pick,
    val prompt: String = "",
    val apps: List<AppRef> = emptyList(),
    val busy: Boolean = false,
    val error: String? = null,
)

class BuilderViewModel(private val c: AppContainer, val gid: String, val changeSpaceId: String?) : ViewModel() {
    val ui = MutableStateFlow(BuilderUi())
    private var buildJob: Job? = null

    init {
        viewModelScope.launch {
            runCatching { c.api.apps() }.onSuccess { apps -> ui.update { it.copy(apps = apps) } }
        }
    }

    fun setPrompt(p: String) = ui.update { it.copy(prompt = p, error = null) }

    private fun created(sp: Space, onOpen: (String) -> Unit) {
        c.hub.peek(gid)?.upsertSpace(sp)
        onOpen(sp.id)
    }

    fun createSpace(appId: String?, name: String?, emoji: String?, onOpen: (String) -> Unit) {
        ui.update { it.copy(busy = true, error = null) }
        viewModelScope.launch {
            runCatching { c.api.createSpace(gid, name, emoji, appId) }
                .onSuccess { sp -> ui.update { it.copy(busy = false) }; created(sp, onOpen) }
                .onFailure { e -> ui.update { it.copy(busy = false, error = e.message) } }
        }
    }

    var theme: String = "light"

    /**
     * "Start from a template": with no description, create the space from the template as it is;
     * with one, remix the template into a new app (then preview + publish like any build).
     */
    fun pickTemplate(app: AppRef, onOpen: (String) -> Unit) {
        if (ui.value.prompt.isBlank()) createSpace(app.id, null, null, onOpen) else build(template = app)
    }

    fun build(template: AppRef? = null) {
        val prompt = ui.value.prompt.trim()
        if (prompt.isEmpty()) return
        ui.update { it.copy(phase = BuildPhase.Building(prompt, System.currentTimeMillis(), template), error = null) }
        buildJob = viewModelScope.launch {
            runCatching { c.api.createDraft(gid, prompt, changeSpaceId, theme, templateId = template?.id) }
                .onSuccess { d -> ui.update { it.copy(phase = BuildPhase.Result(d)) } }
                .onFailure { e -> ui.update { it.copy(phase = BuildPhase.Pick, error = e.message ?: "The build failed. Try again?") } }
        }
    }

    fun cancelBuild() {
        buildJob?.cancel()
        ui.update { it.copy(phase = BuildPhase.Pick) }
    }

    fun tryAgain() = ui.update { it.copy(phase = BuildPhase.Pick, error = null) }

    fun publish(draft: Draft, name: String, emoji: String, onOpen: (String) -> Unit) {
        ui.update { it.copy(busy = true, error = null) }
        viewModelScope.launch {
            runCatching { c.api.publishDraft(gid, draft.id, changeSpaceId, name.trim(), emoji.trim()) }
                .onSuccess { sp -> ui.update { it.copy(busy = false) }; created(sp, onOpen) }
                .onFailure { e -> ui.update { it.copy(busy = false, error = e.message) } }
        }
    }
}

private val NewExamples = listOf(
    "Footy tipping" to "Footy tipping for the boys, \$10 a week, ladder and a wooden spoon",
    "Secret Santa" to "Secret Santa: draw names privately, \$30 limit, wishlists, and a reveal on Christmas Eve",
    "Trip planner + kitty" to "Trip planner with a shared kitty: who's paid in, what's been spent, and who owes who",
    "Who's driving" to "Who's driving this weekend: a rotating roster, swaps, and a reminder the night before",
)

private val ChangeExamples = listOf(
    "Add a leaderboard" to "Add a season leaderboard with everyone's totals",
    "Friday reminders" to "Remind whoever's up on Friday at 5pm",
    "Undo button" to "Let people undo their last entry",
    "More fun" to "Make the page more fun: bigger emoji, confetti when someone wins",
)

// Seconds at which each step ticks over. Real builds take 2–4 minutes; the last step holds until done.
private val Steps = listOf(
    "Designing the state" to 0,
    "Writing the actions" to 25,
    "Drawing the page" to 60,
    "Bots are playtesting…" to 110,
)

/**
 * New space / Change this app. Templates, or describe it → build (timed steps) → preview,
 * what it can do, playtest badge → publish.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BuilderSheet(
    gid: String,
    groupName: String,
    changeSpace: Space?,
    onDismiss: () -> Unit,
    onOpenSpace: (String) -> Unit,
) {
    val c = LocalContainer.current
    val vm: BuilderViewModel = viewModel(key = "builder-$gid-${changeSpace?.id}") { BuilderViewModel(c, gid, changeSpace?.id) }
    val ui by vm.ui.collectAsStateWithLifecycle()
    vm.theme = if (androidx.compose.foundation.isSystemInDarkTheme()) "dark" else "light"
    val building = ui.phase is BuildPhase.Building
    val sheet = rememberModalBottomSheetState(
        skipPartiallyExpanded = true,
        confirmValueChange = { it != SheetValue.Hidden || vm.ui.value.phase !is BuildPhase.Building },
    )

    ModalBottomSheet(
        onDismissRequest = { if (!building) { vm.tryAgain(); onDismiss() } },
        sheetState = sheet,
        containerColor = Tokens.bg,
    ) {
        AnimatedContent(
            targetState = ui.phase,
            transitionSpec = { fadeIn() togetherWith fadeOut() },
            contentKey = { it::class },
            label = "builder-phase",
        ) { phase ->
            Column(
                Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .imePadding()
                    .navigationBarsPadding()
                    .padding(horizontal = 20.dp)
                    .padding(bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                when (phase) {
                    BuildPhase.Pick -> PickPhase(ui, vm, changeSpace, onOpenSpace)
                    is BuildPhase.Building -> BuildingPhase(phase, onCancel = vm::cancelBuild)
                    is BuildPhase.Result -> ResultPhase(phase.draft, ui, vm, groupName, changeSpace, onOpenSpace)
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun PickPhase(ui: BuilderUi, vm: BuilderViewModel, changeSpace: Space?, onOpenSpace: (String) -> Unit) {
    val view = LocalView.current
    var justChat by remember { mutableStateOf(false) }
    val app = changeSpace?.app

    Text(
        if (changeSpace == null) "New space" else if (app != null) "Change this app" else "Add an app",
        style = MaterialTheme.typography.headlineMedium, color = Tokens.text,
    )

    if (changeSpace == null) {
        val remixing = ui.prompt.isNotBlank()
        Text("Start from a template", style = MaterialTheme.typography.titleMedium, color = Tokens.text)
        val templates = ui.apps.ifEmpty {
            listOf(AppRef("golf", "Golf", "⛳"), AppRef("weekly-video", "Weekly video", "🎥"))
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            templates.forEach { a ->
                TemplateTile(a.emoji, a.name, a.description, enabled = !ui.busy, badge = if (remixing) "Remix ✦" else null) {
                    Haptics.light(view)
                    vm.pickTemplate(a, onOpenSpace)
                }
            }
            TemplateTile("💬", "Just chat", "A plain chat space", enabled = !ui.busy) { justChat = true }
        }
        Text(
            if (remixing) "Tap a template to remix it with your description below."
            else "Tap one to start it as it is, or describe a twist below first to remix it.",
            style = MaterialTheme.typography.bodySmall,
            color = if (remixing) Tokens.accent else Tokens.muted,
        )
        Spacer(Modifier.height(4.dp))
        Text("Or describe it", style = MaterialTheme.typography.titleMedium, color = Tokens.text)
    } else if (app != null) {
        ShoutCard(Modifier.fillMaxWidth()) {
            Column {
                Text("${app.emoji} ${app.name}", style = MaterialTheme.typography.titleMedium, color = Tokens.text)
                if (app.description.isNotBlank()) Text(app.description, style = MaterialTheme.typography.bodySmall)
            }
        }
        Text("What should change? The space keeps its state.", style = MaterialTheme.typography.bodyMedium, color = Tokens.muted)
    } else {
        Text("Describe what ${changeSpace.emoji} ${changeSpace.name} should do. The chat stays as it is.",
            style = MaterialTheme.typography.bodyMedium, color = Tokens.muted)
    }

    ShoutTextField(
        value = ui.prompt, onValueChange = vm::setPrompt,
        modifier = Modifier.fillMaxWidth(),
        placeholder = if (changeSpace?.app != null) "Add a leaderboard and remind people on Fridays" else NewExamples[0].second,
        singleLine = false, minLines = 4,
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
    )
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        (if (changeSpace?.app != null) ChangeExamples else NewExamples).forEach { (label, full) ->
            Capsule(label, onClick = { Haptics.light(view); vm.setPrompt(full) })
        }
    }
    ui.error?.let { ErrorBanner(it) }
    PrimaryButton("Build it ✦", onClick = { vm.build() }, modifier = Modifier.fillMaxWidth(), enabled = ui.prompt.isNotBlank() && !ui.busy)
    Text("Building takes a few minutes. Bots playtest it before you see it.", style = MaterialTheme.typography.bodySmall)

    if (justChat) {
        var name by remember { mutableStateOf("") }
        var emoji by remember { mutableStateOf("💬") }
        AlertDialog(
            onDismissRequest = { justChat = false },
            title = { Text("Just chat") },
            text = {
                Column {
                    ShoutTextField(emoji, { emoji = it.take(8) }, Modifier.fillMaxWidth(), label = "Emoji")
                    Spacer(Modifier.height(8.dp))
                    ShoutTextField(name, { name = it.take(40) }, Modifier.fillMaxWidth(), label = "Name", placeholder = "Banter")
                }
            },
            confirmButton = {
                TextButton(enabled = !ui.busy, onClick = {
                    justChat = false
                    vm.createSpace(null, name.trim().ifEmpty { "Chat" }, emoji.trim().ifEmpty { "💬" }, onOpenSpace)
                }) { Text("Create") }
            },
            dismissButton = { TextButton(onClick = { justChat = false }) { Text("Cancel") } },
        )
    }
}

@Composable
private fun TemplateTile(emoji: String, title: String, sub: String, enabled: Boolean, badge: String? = null, onClick: () -> Unit) {
    Column(
        Modifier
            .width(148.dp)
            .height(96.dp)
            .clip(Radius.card)
            .background(Tokens.surface)
            .border(1.dp, if (badge != null) Tokens.accent.copy(alpha = 0.6f) else Tokens.border, Radius.card)
            .clickable(enabled = enabled, onClick = onClick)
            .padding(12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(emoji, fontSize = 26.sp, modifier = Modifier.weight(1f))
            if (badge != null) {
                Text(
                    badge, style = MaterialTheme.typography.labelSmall, color = Tokens.accent, fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.clip(Radius.capsule).background(Tokens.accent.copy(alpha = 0.12f)).padding(horizontal = 7.dp, vertical = 2.dp),
                )
            }
        }
        Spacer(Modifier.height(4.dp))
        Text(title, style = MaterialTheme.typography.titleSmall, color = Tokens.text, maxLines = 1)
        if (sub.isNotBlank()) Text(sub, style = MaterialTheme.typography.bodySmall.copy(fontSize = 11.sp), maxLines = 1)
    }
}

@Composable
private fun BuildingPhase(p: BuildPhase.Building, onCancel: () -> Unit) {
    var elapsed by remember { mutableLongStateOf(0L) }
    LaunchedEffect(p.startedAt) {
        while (true) {
            elapsed = (System.currentTimeMillis() - p.startedAt) / 1000
            delay(500)
        }
    }
    val t = rememberInfiniteTransition(label = "gradient")
    val shift by t.animateFloat(0f, 1f, infiniteRepeatable(tween(3200, easing = LinearEasing), RepeatMode.Reverse), label = "shift")
    val current = Steps.indexOfLast { elapsed >= it.second }

    Text(
        p.template?.let { "Remixing ${it.emoji} ${it.name}…" } ?: "Building…",
        style = MaterialTheme.typography.headlineMedium, color = Tokens.text,
    )
    Text("“${p.prompt}”", style = MaterialTheme.typography.bodyMedium, color = Tokens.muted, maxLines = 3)
    Box(
        Modifier
            .fillMaxWidth()
            .clip(Radius.card)
            .background(
                Brush.linearGradient(
                    colors = listOf(Tokens.accent.copy(alpha = 0.18f), Tokens.amber.copy(alpha = 0.22f), Tokens.accent.copy(alpha = 0.10f)),
                    start = Offset(shift * 800f - 400f, 0f),
                    end = Offset(shift * 800f + 600f, 900f),
                ),
            )
            .padding(20.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Steps.forEachIndexed { i, (label, _) ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(26.dp), contentAlignment = Alignment.Center) {
                        when {
                            i < current -> Box(Modifier.size(24.dp).clip(CircleShape).background(Tokens.good), contentAlignment = Alignment.Center) {
                                Text("✓", color = Tokens.accentText, fontWeight = FontWeight.Bold, fontSize = 13.sp)
                            }
                            i == current -> CircularProgressIndicator(Modifier.size(22.dp), color = Tokens.accent, strokeWidth = 2.5.dp)
                            else -> Box(Modifier.size(12.dp).clip(CircleShape).background(Tokens.border))
                        }
                    }
                    Spacer(Modifier.width(14.dp))
                    Text(
                        label,
                        style = MaterialTheme.typography.titleMedium,
                        color = if (i <= current) Tokens.text else Tokens.muted,
                        fontWeight = if (i == current) FontWeight.SemiBold else FontWeight.Normal,
                    )
                }
            }
        }
    }
    Text(
        "%d:%02d · usually 2–4 minutes. Keep this open.".format(elapsed / 60, elapsed % 60),
        style = MaterialTheme.typography.bodySmall,
    )
    SecondaryButton("Cancel", onClick = onCancel, modifier = Modifier.fillMaxWidth())
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ResultPhase(
    draft: Draft, ui: BuilderUi, vm: BuilderViewModel, groupName: String,
    changeSpace: Space?, onOpenSpace: (String) -> Unit,
) {
    var name by remember(draft.id) { mutableStateOf(changeSpace?.name ?: draft.name) }
    var emoji by remember(draft.id) { mutableStateOf(changeSpace?.emoji ?: draft.emoji) }
    val density = androidx.compose.ui.platform.LocalDensity.current
    val screenH = with(density) { androidx.compose.ui.platform.LocalWindowInfo.current.containerSize.height.toDp() }
    val view = LocalView.current

    Row(verticalAlignment = Alignment.CenterVertically) {
        ShoutTextField(emoji, { emoji = it.take(8) }, Modifier.width(76.dp), textStyle = MaterialTheme.typography.headlineMedium)
        Spacer(Modifier.width(10.dp))
        ShoutTextField(name, { name = it.take(40) }, Modifier.weight(1f), textStyle = MaterialTheme.typography.titleLarge)
    }
    if (draft.description.isNotBlank()) Text(draft.description, style = MaterialTheme.typography.bodyMedium, color = Tokens.muted)

    Box(
        Modifier
            .fillMaxWidth()
            .height(screenH * 0.6f)
            .clip(RoundedCornerShape(22.dp))
            .border(1.dp, Tokens.border, RoundedCornerShape(22.dp)),
    ) {
        if (draft.previewUrl.isNotBlank()) {
            PinnedPage(
                url = draft.previewUrl, loadSerial = 0,
                onHaptic = { com.example.shout.util.Haptics.perform(view, it) },
                onOpenChat = {},
            )
        } else {
            Text("No preview available", color = Tokens.muted, modifier = Modifier.align(Alignment.Center))
        }
    }

    val tools = draft.tools.filter { !it.system }
    if (tools.isNotEmpty()) {
        Text("What it can do", style = MaterialTheme.typography.titleMedium, color = Tokens.text)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            tools.forEach { t -> Capsule(t.displayTitle, leading = toolIconEmoji(t.icon)) }
        }
    }

    PlaytestBadge(draft)
    ui.error?.let { ErrorBanner(it) }
    PrimaryButton(
        if (changeSpace != null) "Update ${changeSpace.name}" else "Publish to $groupName",
        onClick = { Haptics.light(view); vm.publish(draft, name, emoji, onOpenSpace) },
        modifier = Modifier.fillMaxWidth(), loading = ui.busy, enabled = name.isNotBlank(),
    )
    SecondaryButton("Try again", onClick = vm::tryAgain, modifier = Modifier.fillMaxWidth(), enabled = !ui.busy)
}

@Composable
private fun PlaytestBadge(draft: Draft) {
    val pt = draft.playtest
    val ok = pt.ok && pt.errors.isEmpty()
    Column(
        Modifier
            .fillMaxWidth()
            .clip(Radius.input)
            .background((if (ok) Tokens.good else Tokens.bad).copy(alpha = 0.10f))
            .padding(12.dp),
    ) {
        Text(
            if (ok) "✓ ${pt.moves} bot moves, no crashes" else "✕ Playtest found problems (${pt.moves} moves)",
            color = if (ok) Tokens.good else Tokens.bad,
            style = MaterialTheme.typography.titleSmall,
        )
        pt.errors.take(5).forEach { e ->
            Text("• $e", style = MaterialTheme.typography.bodySmall.copy(color = Tokens.bad), modifier = Modifier.padding(top = 4.dp))
        }
        if (pt.errors.size > 5) Text("…and ${pt.errors.size - 5} more", style = MaterialTheme.typography.bodySmall)
    }
}
