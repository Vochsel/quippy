package com.example.shout.ui.welcome

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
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
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import com.example.shout.AppContainer
import com.example.shout.DeepLink
import com.example.shout.MainActivity
import com.example.shout.data.GroupSummary
import com.example.shout.ui.LocalContainer
import com.example.shout.ui.components.Capsule
import com.example.shout.ui.components.ErrorBanner
import com.example.shout.ui.components.PrimaryButton
import com.example.shout.ui.components.SecondaryButton
import com.example.shout.ui.components.ServerDialog
import com.example.shout.ui.components.ShoutCard
import com.example.shout.ui.components.ShoutTextField
import com.example.shout.ui.theme.Radius
import com.example.shout.ui.theme.Tokens
import com.example.shout.util.Haptics
import com.example.shout.util.Share
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

enum class WelcomeStep { Name, Choose, Create, Join, Invite }

data class WelcomeUi(
    val step: WelcomeStep,
    val busy: Boolean = false,
    val error: String? = null,
    val created: GroupSummary? = null,
)

class WelcomeViewModel(private val c: AppContainer, registered: Boolean) : ViewModel() {
    val ui = MutableStateFlow(WelcomeUi(if (registered) WelcomeStep.Choose else WelcomeStep.Name))

    fun go(step: WelcomeStep) = ui.update { it.copy(step = step, error = null) }

    fun register(name: String, onDone: () -> Unit) = run {
        val n = name.trim()
        if (n.isEmpty()) return@run ui.update { it.copy(error = "What should we call you?") }
        ui.update { it.copy(busy = true, error = null) }
        viewModelScope.launch {
            runCatching { c.api.register(n) }
                .onSuccess { r ->
                    // Sign in last: it flips the nav graph's signed-in state.
                    ui.update { it.copy(busy = false, step = WelcomeStep.Choose) }
                    c.session.signIn(r.token, r.user)
                    onDone()
                }
                .onFailure { e -> ui.update { it.copy(busy = false, error = e.message) } }
        }
    }

    fun create(name: String, emoji: String, starters: List<String>) {
        val n = name.trim()
        if (n.isEmpty()) return ui.update { it.copy(error = "Give your group a name") }
        ui.update { it.copy(busy = true, error = null) }
        viewModelScope.launch {
            runCatching { c.api.createGroup(n, emoji.trim().ifEmpty { null }, starters) }
                .onSuccess { g -> ui.update { it.copy(busy = false, created = g, step = WelcomeStep.Invite) } }
                .onFailure { e -> ui.update { it.copy(busy = false, error = e.message) } }
        }
    }

    fun join(code: String, onJoined: (String) -> Unit) {
        if (code.length < 6) return ui.update { it.copy(error = "Codes are 6 letters and numbers") }
        ui.update { it.copy(busy = true, error = null) }
        viewModelScope.launch {
            runCatching { c.api.joinGroup(code) }
                .onSuccess { g -> ui.update { it.copy(busy = false) }; onJoined(g.id) }
                .onFailure { e -> ui.update { it.copy(busy = false, error = e.message) } }
        }
    }
}

private val GroupEmoji = listOf("🍻", "⛳", "🎥", "🏉", "🏖️", "🎲", "🍕", "🎮", "🏠", "🔥", "🐐", "❤️")

@Composable
fun WelcomeScreen(
    registered: Boolean,
    onOpenGroup: (String) -> Unit,
    onDone: () -> Unit,
    onBack: (() -> Unit)?,
) {
    val c = LocalContainer.current
    val vm: WelcomeViewModel = viewModel { WelcomeViewModel(c, registered) }
    val ui by vm.ui.collectAsStateWithLifecycle()
    var showServer by remember { mutableStateOf(false) }

    // An invite link opened before signing up: jump straight to "Join" with the code filled in.
    val pendingLink by c.deepLink.collectAsStateWithLifecycle()
    var joinCode by remember { mutableStateOf("") }
    LaunchedEffect(pendingLink) {
        val l = pendingLink
        if (l is DeepLink.Join && !registered) {
            joinCode = l.code
            c.deepLink.value = null
        }
    }

    val canGoBack = when (ui.step) {
        WelcomeStep.Name -> false
        WelcomeStep.Choose -> onBack != null
        WelcomeStep.Invite -> false
        else -> true
    }
    val back = {
        when (ui.step) {
            WelcomeStep.Create, WelcomeStep.Join -> vm.go(WelcomeStep.Choose)
            WelcomeStep.Choose -> onBack?.invoke()
            else -> Unit
        }
    }
    BackHandler(enabled = canGoBack) { back() }

    Box(
        Modifier
            .fillMaxSize()
            .background(Tokens.bg)
            .systemBarsPadding()
            .imePadding(),
    ) {
        if (canGoBack) {
            IconButton(onClick = { back() }, modifier = Modifier.padding(4.dp)) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back", tint = Tokens.text)
            }
        }
        AnimatedContent(
            targetState = ui.step,
            transitionSpec = { (fadeIn() + slideInHorizontally { it / 6 }) togetherWith fadeOut() },
            label = "welcome-step",
            modifier = Modifier.fillMaxSize(),
        ) { step ->
            Column(
                Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 24.dp, vertical = 56.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                when (step) {
                    WelcomeStep.Name -> NameStep(ui, onSubmit = { vm.register(it) {} }, onServer = { showServer = true })
                    WelcomeStep.Choose -> ChooseStep(
                        onCreate = { vm.go(WelcomeStep.Create) },
                        onJoin = { vm.go(WelcomeStep.Join) },
                        onSkip = if (!registered) onDone else null,
                    )
                    WelcomeStep.Create -> CreateStep(ui, onCreate = vm::create)
                    WelcomeStep.Join -> JoinStep(ui, joinCode, { joinCode = it }) { code ->
                        vm.join(code) { gid ->
                            c.deepLink.value = null
                            onOpenGroup(gid)
                        }
                    }
                    WelcomeStep.Invite -> ui.created?.let { g -> InviteStep(g, c.api.baseUrl, onOpen = { onOpenGroup(g.id) }) }
                }
            }
        }
    }

    if (showServer) ServerDialog(onDismiss = { showServer = false })

    // If an invite link is waiting and we just registered, go straight to Join.
    LaunchedEffect(ui.step, joinCode) {
        if (ui.step == WelcomeStep.Choose && joinCode.length == 6 && !registered) vm.go(WelcomeStep.Join)
    }
}

@Composable
private fun Wordmark() {
    Text(
        "Shout",
        style = TextStyle(fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Black, fontSize = 64.sp, letterSpacing = (-2).sp),
        color = Tokens.accent,
    )
}

@Composable
private fun androidx.compose.foundation.layout.ColumnScope.NameStep(ui: WelcomeUi, onSubmit: (String) -> Unit, onServer: () -> Unit) {
    var name by remember { mutableStateOf("") }
    Spacer(Modifier.height(32.dp))
    Wordmark()
    Text(
        "Your groups, with a little AI that builds you things.",
        style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.Normal),
        color = Tokens.text,
    )
    Spacer(Modifier.height(24.dp))
    ShoutTextField(
        value = name, onValueChange = { name = it.take(40) },
        modifier = Modifier.fillMaxWidth(),
        label = "What do your mates call you?",
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, imeAction = ImeAction.Go),
        keyboardActions = KeyboardActions(onGo = { onSubmit(name) }),
    )
    ui.error?.let { ErrorBanner(it) }
    PrimaryButton("Let's go", onClick = { onSubmit(name) }, modifier = Modifier.fillMaxWidth(),
        enabled = name.isNotBlank(), loading = ui.busy)
    Spacer(Modifier.height(40.dp))
    Text(
        "Server",
        color = Tokens.muted,
        style = MaterialTheme.typography.bodySmall,
        modifier = Modifier
            .align(Alignment.CenterHorizontally)
            .clip(Radius.capsule)
            .clickable(onClick = onServer)
            .padding(horizontal = 12.dp, vertical = 6.dp),
    )
}

@Composable
private fun androidx.compose.foundation.layout.ColumnScope.ChooseStep(onCreate: () -> Unit, onJoin: () -> Unit, onSkip: (() -> Unit)?) {
    Spacer(Modifier.height(24.dp))
    Text("Get your group going", style = MaterialTheme.typography.headlineLarge, color = Tokens.text)
    Text("Start one for your mates, or jump into one with a code.", color = Tokens.muted, style = MaterialTheme.typography.bodyMedium)
    Spacer(Modifier.height(8.dp))
    ChoiceCard("🎉", "Create a group", "Name it, pick a couple of starters, invite everyone.", onCreate)
    ChoiceCard("🔑", "Join with a code", "Someone sent you a 6-character code or link.", onJoin)
    if (onSkip != null) {
        Spacer(Modifier.height(8.dp))
        Text(
            "Skip for now",
            color = Tokens.muted,
            modifier = Modifier
                .align(Alignment.CenterHorizontally)
                .clip(Radius.capsule)
                .clickable(onClick = onSkip)
                .padding(horizontal = 12.dp, vertical = 6.dp),
        )
    }
}

@Composable
private fun ChoiceCard(emoji: String, title: String, body: String, onClick: () -> Unit) {
    ShoutCard(Modifier.fillMaxWidth(), onClick = onClick) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            com.example.shout.ui.components.EmojiCircle(emoji, 52.dp)
            Spacer(Modifier.width(16.dp))
            Column(Modifier.weight(1f)) {
                Text(title, style = MaterialTheme.typography.titleMedium, color = Tokens.text)
                Text(body, style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun CreateStep(ui: WelcomeUi, onCreate: (String, String, List<String>) -> Unit) {
    var name by remember { mutableStateOf("") }
    var emoji by remember { mutableStateOf("🍻") }
    var golf by remember { mutableStateOf(false) }
    var video by remember { mutableStateOf(false) }
    val view = LocalView.current

    Text("Create a group", style = MaterialTheme.typography.headlineLarge, color = Tokens.text)
    ShoutTextField(
        value = name, onValueChange = { name = it.take(40) }, modifier = Modifier.fillMaxWidth(),
        label = "Group name", placeholder = "The Boys",
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words),
    )
    Text("Emoji", style = MaterialTheme.typography.titleSmall, color = Tokens.text)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        GroupEmoji.forEach { e ->
            Box(
                Modifier
                    .size(48.dp)
                    .clip(CircleShape)
                    .background(if (e == emoji) Tokens.accent.copy(alpha = 0.16f) else Tokens.surface)
                    .border(if (e == emoji) 2.dp else 1.dp, if (e == emoji) Tokens.accent else Tokens.border, CircleShape)
                    .clickable { emoji = e; Haptics.light(view) },
                contentAlignment = Alignment.Center,
            ) { Text(e, fontSize = 22.sp) }
        }
        ShoutTextField(
            value = if (emoji in GroupEmoji) "" else emoji,
            onValueChange = { v -> if (v.isNotBlank()) emoji = v.trim().take(8) },
            modifier = Modifier.width(110.dp), placeholder = "Other",
        )
    }
    Text("Start with", style = MaterialTheme.typography.titleSmall, color = Tokens.text)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Capsule("Golf", leading = "⛳", selected = golf, onClick = { golf = !golf; Haptics.light(view) })
        Capsule("Weekly video", leading = "🎥", selected = video, onClick = { video = !video; Haptics.light(view) })
    }
    Text("You can add more spaces any time.", style = MaterialTheme.typography.bodySmall)
    ui.error?.let { ErrorBanner(it) }
    PrimaryButton(
        "Create group",
        onClick = { onCreate(name, emoji, buildList { if (golf) add("golf"); if (video) add("weekly-video") }) },
        modifier = Modifier.fillMaxWidth(), enabled = name.isNotBlank(), loading = ui.busy,
    )
}

@Composable
private fun JoinStep(ui: WelcomeUi, code: String, onCode: (String) -> Unit, onJoin: (String) -> Unit) {
    Text("Join with a code", style = MaterialTheme.typography.headlineLarge, color = Tokens.text)
    Text("Paste the code or the invite link.", color = Tokens.muted, style = MaterialTheme.typography.bodyMedium)
    ShoutTextField(
        value = code,
        onValueChange = { raw ->
            // Paste-friendly: accept a whole invite link and keep just the code.
            val fromLink = Regex("/j/([A-Za-z0-9]+)").find(raw)?.groupValues?.get(1)
            onCode(MainActivity.cleanCode(fromLink ?: raw))
        },
        modifier = Modifier.fillMaxWidth(),
        placeholder = "ABC123",
        textStyle = MaterialTheme.typography.headlineMedium.copy(letterSpacing = 6.sp, textAlign = TextAlign.Center, fontWeight = FontWeight.Bold),
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters, autoCorrectEnabled = false, imeAction = ImeAction.Go),
        keyboardActions = KeyboardActions(onGo = { onJoin(code) }),
    )
    ui.error?.let { ErrorBanner(it) }
    PrimaryButton("Join", onClick = { onJoin(code) }, modifier = Modifier.fillMaxWidth(), enabled = code.length == 6, loading = ui.busy)
}

@Composable
private fun InviteStep(g: GroupSummary, baseUrl: String, onOpen: () -> Unit) {
    val ctx = LocalContext.current
    Spacer(Modifier.height(16.dp))
    Text("${g.emoji} ${g.name} is ready", style = MaterialTheme.typography.headlineLarge, color = Tokens.text)
    Text("Get your mates in. They open the link or type the code.", color = Tokens.muted, style = MaterialTheme.typography.bodyMedium)
    InviteCard(g.name, g.inviteCode, baseUrl)
    PrimaryButton("Open ${g.name}", onClick = onOpen, modifier = Modifier.fillMaxWidth())
    SecondaryButton("Copy link", onClick = {
        Share.copy(ctx, "Invite", "$baseUrl/j/${g.inviteCode}", "Invite link copied")
    }, modifier = Modifier.fillMaxWidth())
}

/** Big code + Share button. Shared with Group info. */
@Composable
fun InviteCard(groupName: String, code: String, baseUrl: String, modifier: Modifier = Modifier) {
    val ctx = LocalContext.current
    ShoutCard(modifier.fillMaxWidth(), padding = androidx.compose.foundation.layout.PaddingValues(24.dp)) {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
            Text("INVITE CODE", style = MaterialTheme.typography.labelMedium, color = Tokens.muted, letterSpacing = 2.sp)
            Spacer(Modifier.height(8.dp))
            Text(
                code,
                style = TextStyle(fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Black, fontSize = 44.sp, letterSpacing = 8.sp),
                color = Tokens.text,
            )
            Spacer(Modifier.height(4.dp))
            Text("$baseUrl/j/$code", style = MaterialTheme.typography.bodySmall, textAlign = TextAlign.Center)
            Spacer(Modifier.height(16.dp))
            PrimaryButton(
                "Share invite",
                onClick = { Share.text(ctx, Share.inviteText(groupName, baseUrl, code), "Invite to $groupName") },
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}
