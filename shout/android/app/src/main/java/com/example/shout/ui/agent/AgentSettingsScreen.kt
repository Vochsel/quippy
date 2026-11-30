package com.example.shout.ui.agent

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import com.example.shout.AppContainer
import com.example.shout.data.AgentRun
import com.example.shout.data.AgentSettings
import com.example.shout.data.AgentTask
import com.example.shout.data.GroupLive
import com.example.shout.data.SecretInfo
import com.example.shout.data.ShoutException
import com.example.shout.data.TaskSchedule
import com.example.shout.ui.LocalContainer
import com.example.shout.ui.chat.AgentAvatar
import com.example.shout.ui.components.ErrorBanner
import com.example.shout.ui.components.LocalToaster
import com.example.shout.ui.components.SecondaryButton
import com.example.shout.ui.components.ShoutCard
import com.example.shout.ui.components.ShoutTextField
import com.example.shout.ui.components.shoutFieldColors
import com.example.shout.ui.theme.Radius
import com.example.shout.ui.theme.Tokens
import com.example.shout.util.Time
import com.example.shout.util.obj
import com.example.shout.util.str
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonElement

/** One independently loaded part of the screen. */
data class Loadable<T>(val loading: Boolean = true, val data: T? = null, val error: String? = null)

/** AGENT.md "Agent settings": identity, mode, allowed sites, vault, scheduled tasks, activity, memory. */
class AgentSettingsViewModel(private val c: AppContainer, val gid: String) : ViewModel() {
    val conn = c.hub.acquire(gid)
    val live = conn.live

    val settings = MutableStateFlow(Loadable<AgentSettings>())
    val secrets = MutableStateFlow(Loadable<List<SecretInfo>>())
    val tasks = MutableStateFlow(Loadable<List<AgentTask>>())
    val activity = MutableStateFlow(Loadable<List<AgentRun>>())
    val saving = MutableStateFlow(false)
    val messages = MutableSharedFlow<Pair<String, Boolean>>(extraBufferCapacity = 4)

    init {
        refresh()
    }

    override fun onCleared() = c.hub.release(conn)

    private fun friendly(e: Throwable, what: String): String =
        if ((e as? ShoutException)?.code == 404) "This server doesn't have $what yet." else e.message ?: "Couldn't load $what."

    private fun <T> load(into: MutableStateFlow<Loadable<T>>, what: String, block: suspend () -> T) {
        into.update { it.copy(loading = true, error = null) }
        viewModelScope.launch {
            runCatching { block() }
                .onSuccess { d -> into.value = Loadable(false, d, null) }
                .onFailure { e -> into.update { Loadable(false, it.data, friendly(e, what)) } }
        }
    }

    fun refresh() {
        load(settings, "the group agent") { c.api.agentSettings(gid) }
        loadSecrets()
        loadTasks()
        load(activity, "agent activity") { c.api.agentActivity(gid).sortedByDescending { it.at } }
    }

    private fun loadSecrets() = load(secrets, "a vault") { c.api.secrets(gid) }
    private fun loadTasks() = load(tasks, "scheduled tasks") { c.api.agentTasks(gid).sortedBy { it.next ?: Long.MAX_VALUE } }

    /** PATCH only the given fields; the change shows at once and is undone if the server refuses. */
    fun save(name: String? = null, emoji: String? = null, mode: String? = null, hosts: List<String>? = null, onDone: () -> Unit = {}) {
        val before = settings.value.data ?: AgentSettings()
        val optimistic = before.copy(
            name = name ?: before.name, emoji = emoji ?: before.emoji,
            mode = mode ?: before.mode, allowedHosts = hosts ?: before.allowedHosts,
        )
        settings.update { it.copy(data = optimistic) }
        saving.value = true
        viewModelScope.launch {
            runCatching { c.api.updateAgent(gid, name, emoji, mode, hosts) }
                .onSuccess { s ->
                    // Some servers answer with a partial object; keep what we know.
                    val merged = s.copy(memory = s.memory.ifEmpty { before.memory })
                    settings.update { it.copy(data = merged, error = null) }
                    conn.updateAgent(merged)
                    onDone()
                }
                .onFailure { e ->
                    settings.update { it.copy(data = before) }
                    messages.tryEmit((e.message ?: "Couldn't save") to true)
                }
            saving.value = false
        }
    }

    fun addSecret(name: String, value: String, description: String, onResult: (String?) -> Unit) {
        viewModelScope.launch {
            runCatching { c.api.addSecret(gid, name, value, description.ifBlank { null }) }
                .onSuccess {
                    onResult(null)
                    messages.tryEmit("🔑 Saved $name" to false)
                    loadSecrets()
                }
                .onFailure { e -> onResult(e.message ?: "Couldn't save the secret") }
        }
    }

    fun deleteSecret(name: String) {
        secrets.update { s -> s.copy(data = s.data?.filter { it.name != name }) }
        viewModelScope.launch {
            runCatching { c.api.deleteSecret(gid, name) }
                .onSuccess { messages.tryEmit("Removed $name" to false) }
                .onFailure { e -> messages.tryEmit((e.message ?: "Couldn't remove it") to true); loadSecrets() }
        }
    }

    fun cancelTask(id: String) {
        tasks.update { s -> s.copy(data = s.data?.filter { it.id != id }) }
        viewModelScope.launch {
            runCatching { c.api.cancelTask(gid, id) }
                .onSuccess { messages.tryEmit("Cancelled" to false) }
                .onFailure { e -> messages.tryEmit((e.message ?: "Couldn't cancel it") to true); loadTasks() }
        }
    }
}

private val Modes = listOf(
    Triple("off", "Off", "No agent in this group."),
    Triple("quiet", "Quiet", "Only when someone @mentions it, starts with its name, or asks privately."),
    Triple("helpful", "Helpful", "Also adds the odd reaction, and now and then offers to help."),
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AgentSettingsScreen(gid: String, onBack: () -> Unit) {
    val c = LocalContainer.current
    val vm: AgentSettingsViewModel = viewModel(key = "agent-settings-$gid") { AgentSettingsViewModel(c, gid) }
    val live by vm.live.collectAsStateWithLifecycle()
    val settings by vm.settings.collectAsStateWithLifecycle()
    val secrets by vm.secrets.collectAsStateWithLifecycle()
    val tasks by vm.tasks.collectAsStateWithLifecycle()
    val activity by vm.activity.collectAsStateWithLifecycle()
    val saving by vm.saving.collectAsStateWithLifecycle()
    val toaster = LocalToaster.current
    var addingSecret by remember { mutableStateOf(false) }
    var confirmSecret by remember { mutableStateOf<String?>(null) }
    var confirmTask by remember { mutableStateOf<AgentTask?>(null) }

    LaunchedEffect(vm) { vm.messages.collect { (m, err) -> toaster.show(m, error = err) } }

    val s = settings.data
    val name = s?.name ?: live.agent?.name ?: "Shout"

    Scaffold(
        containerColor = Tokens.bg,
        topBar = {
            TopAppBar(
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Tokens.bg),
                navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Tokens.text) } },
                title = { Text("✦ $name", color = Tokens.text, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                actions = { IconButton(onClick = vm::refresh) { Icon(Icons.Filled.Refresh, "Refresh", tint = Tokens.muted) } },
            )
        },
    ) { pad ->
        LazyColumn(
            Modifier.fillMaxSize().padding(top = pad.calculateTopPadding()).navigationBarsPadding(),
            contentPadding = PaddingValues(16.dp),
        ) {
            item(key = "intro") {
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(bottom = 12.dp)) {
                    AgentAvatar(56.dp, s?.emoji ?: live.agent?.emoji)
                    Spacer(Modifier.width(14.dp))
                    Text(
                        "The group's agent. It can use your apps, browse the web and remember things. " +
                            "Anything with consequences waits for someone to tap Approve.",
                        style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f),
                    )
                }
                if (settings.loading && s == null) {
                    Box(Modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = Tokens.accent) }
                }
                settings.error?.let { ErrorBanner(it, Modifier.padding(bottom = 12.dp), action = "Retry", onAction = vm::refresh) }
                if (s?.available == false) {
                    ErrorBanner("AI isn't set up on this server, so the agent stays off for now.", Modifier.padding(bottom = 12.dp))
                }
            }

            if (s != null) {
                item(key = "identity") { IdentityCard(s, saving) { n, e -> vm.save(name = n, emoji = e) } }
                item(key = "mode") { ModeCard(s.mode, enabled = !saving) { vm.save(mode = it) } }
                item(key = "sites") {
                    SitesCard(s.allowedHosts, enabled = !saving, hasComputer = s.computer, onChange = { vm.save(hosts = it) })
                }
            }

            // ---- Vault ----
            section("vault", "Vault")
            item(key = "vault") {
                ShoutCard(Modifier.fillMaxWidth()) {
                    Column {
                        Text(
                            "Logins and member numbers it can type for you without ever seeing them. " +
                                "Values can't be viewed again, by anyone.",
                            style = MaterialTheme.typography.bodySmall,
                        )
                        secrets.error?.let { Spacer(Modifier.height(8.dp)); ErrorBanner(it) }
                        val list = secrets.data.orEmpty()
                        if (secrets.loading && secrets.data == null) LoadingRow()
                        list.forEachIndexed { i, sec ->
                            if (i == 0) Spacer(Modifier.height(8.dp))
                            HorizontalDivider(color = Tokens.border)
                            SecretRow(sec, live, onDelete = { confirmSecret = sec.name })
                        }
                        if (!secrets.loading && secrets.error == null && list.isEmpty()) {
                            Spacer(Modifier.height(8.dp))
                            Text("No secrets yet.", style = MaterialTheme.typography.bodyMedium, color = Tokens.muted)
                        }
                        Spacer(Modifier.height(12.dp))
                        SecondaryButton("🔑 Add a secret", onClick = { addingSecret = true }, modifier = Modifier.fillMaxWidth(),
                            enabled = secrets.error == null || secrets.data != null)
                    }
                }
            }

            // ---- Scheduled ----
            section("scheduled", "Scheduled")
            item(key = "scheduled") {
                ShoutCard(Modifier.fillMaxWidth(), padding = PaddingValues(vertical = 4.dp)) {
                    Column {
                        tasks.error?.let { ErrorBanner(it, Modifier.padding(12.dp)) }
                        if (tasks.loading && tasks.data == null) LoadingRow()
                        val list = tasks.data.orEmpty()
                        list.forEachIndexed { i, t ->
                            if (i > 0) HorizontalDivider(color = Tokens.border)
                            TaskRow(t, live, onCancel = { confirmTask = t })
                        }
                        if (!tasks.loading && tasks.error == null && list.isEmpty()) {
                            Text(
                                "Nothing scheduled. Try “@$name every Friday at 5pm, check the tee times”.",
                                style = MaterialTheme.typography.bodyMedium, color = Tokens.muted, modifier = Modifier.padding(16.dp),
                            )
                        }
                    }
                }
            }

            // ---- Activity ----
            section("activity", "Activity")
            item(key = "activity-state") {
                activity.error?.let { ErrorBanner(it) }
                if (activity.loading && activity.data == null) LoadingRow()
                if (!activity.loading && activity.error == null && activity.data.orEmpty().isEmpty()) {
                    Text("Nothing yet. Runs show up here with every step it took.", style = MaterialTheme.typography.bodyMedium, color = Tokens.muted)
                }
            }
            activity.data.orEmpty().take(50).forEach { run ->
                item(key = "run-${run.id}-${run.at}") { RunCard(run, live) }
            }

            // ---- Memory ----
            section("memory", "Memory")
            item(key = "memory") {
                val notes = s?.memory.orEmpty().mapNotNull { memoryText(it) }
                ShoutCard(Modifier.fillMaxWidth()) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (notes.isEmpty()) {
                            Text(
                                if (s == null) "Not available." else "Nothing yet. It keeps short notes about the group as it goes.",
                                style = MaterialTheme.typography.bodyMedium, color = Tokens.muted,
                            )
                        }
                        notes.forEach { n ->
                            Row {
                                Text("•", color = Tokens.accent, fontWeight = FontWeight.Bold)
                                Spacer(Modifier.width(8.dp))
                                Text(n, style = MaterialTheme.typography.bodyMedium, color = Tokens.text)
                            }
                        }
                    }
                }
                Spacer(Modifier.height(24.dp))
            }
        }
    }

    if (addingSecret) AddSecretDialog(
        onDismiss = { addingSecret = false },
        onSave = { n, v, d, done -> vm.addSecret(n, v, d) { err -> done(err); if (err == null) addingSecret = false } },
    )

    confirmSecret?.let { n ->
        AlertDialog(
            onDismissRequest = { confirmSecret = null },
            title = { Text("Remove $n?") },
            text = { Text("$name won't be able to use it any more.") },
            confirmButton = { TextButton(onClick = { confirmSecret = null; vm.deleteSecret(n) }) { Text("Remove", color = Tokens.bad) } },
            dismissButton = { TextButton(onClick = { confirmSecret = null }) { Text("Keep") } },
        )
    }

    confirmTask?.let { t ->
        AlertDialog(
            onDismissRequest = { confirmTask = null },
            title = { Text("Cancel this task?") },
            text = { Text("“${t.prompt}” · ${describeSchedule(t.schedule)}") },
            confirmButton = { TextButton(onClick = { confirmTask = null; vm.cancelTask(t.id) }) { Text("Cancel task", color = Tokens.bad) } },
            dismissButton = { TextButton(onClick = { confirmTask = null }) { Text("Keep") } },
        )
    }
}

private fun LazyListScope.section(key: String, title: String) {
    item(key = "h-$key") {
        Text(title, style = MaterialTheme.typography.titleLarge, color = Tokens.text, modifier = Modifier.padding(top = 20.dp, bottom = 8.dp))
    }
}

@Composable
private fun LoadingRow() {
    Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
        CircularProgressIndicator(Modifier.size(22.dp), color = Tokens.accent, strokeWidth = 2.dp)
    }
}

@Composable
private fun IdentityCard(s: AgentSettings, saving: Boolean, onSave: (String?, String?) -> Unit) {
    var name by rememberSaveable(s.name) { mutableStateOf(s.name) }
    var emoji by rememberSaveable(s.emoji) { mutableStateOf(s.emoji) }
    val dirty = name.trim() != s.name || emoji.trim() != s.emoji
    ShoutCard(Modifier.fillMaxWidth()) {
        Column {
            Text("Name", style = MaterialTheme.typography.titleSmall, color = Tokens.text)
            Text("People call it by name: “@${name.trim().ifBlank { "Shout" }} what's on Saturday?”", style = MaterialTheme.typography.bodySmall)
            Spacer(Modifier.height(10.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                ShoutTextField(emoji, { emoji = it.take(8) }, Modifier.width(76.dp), label = "Emoji")
                Spacer(Modifier.width(10.dp))
                ShoutTextField(
                    name, { name = it.take(24) }, Modifier.weight(1f), label = "Name",
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words),
                )
            }
            if (dirty) {
                Row(Modifier.fillMaxWidth().padding(top = 6.dp), horizontalArrangement = Arrangement.End) {
                    TextButton(onClick = { name = s.name; emoji = s.emoji }) { Text("Undo", color = Tokens.muted) }
                    TextButton(
                        enabled = name.isNotBlank() && !saving,
                        onClick = {
                            onSave(name.trim().takeIf { it != s.name }, emoji.trim().ifBlank { "✦" }.takeIf { it != s.emoji })
                        },
                    ) { Text("Save", color = Tokens.accent, fontWeight = FontWeight.SemiBold) }
                }
            }
        }
    }
    Spacer(Modifier.height(12.dp))
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ModeCard(mode: String, enabled: Boolean, onMode: (String) -> Unit) {
    ShoutCard(Modifier.fillMaxWidth()) {
        Column {
            Text("Mode", style = MaterialTheme.typography.titleSmall, color = Tokens.text)
            Spacer(Modifier.height(10.dp))
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                Modes.forEachIndexed { i, (id, label, _) ->
                    SegmentedButton(
                        selected = mode == id,
                        onClick = { if (mode != id) onMode(id) },
                        enabled = enabled,
                        shape = SegmentedButtonDefaults.itemShape(i, Modes.size),
                        colors = SegmentedButtonDefaults.colors(
                            activeContainerColor = Tokens.accent.copy(alpha = 0.16f), activeContentColor = Tokens.text,
                            activeBorderColor = Tokens.accent, inactiveBorderColor = Tokens.border,
                            inactiveContainerColor = Tokens.surface,
                        ),
                    ) { Text(label, maxLines = 1) }
                }
            }
            Spacer(Modifier.height(8.dp))
            Text(Modes.firstOrNull { it.first == mode }?.third ?: "", style = MaterialTheme.typography.bodySmall)
        }
    }
    Spacer(Modifier.height(12.dp))
}

/** "https://www.Example.com/path" → "www.example.com". Null if it doesn't look like a host. */
fun normalizeHost(input: String): String? {
    var h = input.trim().lowercase()
    h = h.substringAfter("://")
    h = h.substringBefore('/').substringBefore('?').substringBefore('#')
    h = h.substringAfterLast('@').trimEnd('.')
    if (h.isEmpty() || h.any { it.isWhitespace() }) return null
    if (!h.contains('.') && h.substringBefore(':') != "localhost") return null
    return h
}

@Composable
private fun SitesCard(hosts: List<String>, enabled: Boolean, hasComputer: Boolean, onChange: (List<String>) -> Unit) {
    var draft by rememberSaveable { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    fun add() {
        val h = normalizeHost(draft)
        when {
            h == null -> error = "That doesn't look like a website, e.g. moorepark.com.au"
            hosts.contains(h) -> { error = null; draft = "" }
            else -> { error = null; draft = ""; onChange(hosts + h) }
        }
    }
    ShoutCard(Modifier.fillMaxWidth()) {
        Column {
            Text("Allowed sites", style = MaterialTheme.typography.titleSmall, color = Tokens.text)
            Text(
                if (hosts.isEmpty()) "Any site, for reading. It only books, buys or submits on a site after someone approves it."
                else "It only browses these. It only books, buys or submits after someone approves it.",
                style = MaterialTheme.typography.bodySmall,
            )
            if (!hasComputer) {
                Text("This server has no browser for it yet, so these apply once one is added.",
                    style = MaterialTheme.typography.bodySmall.copy(color = Tokens.accent), modifier = Modifier.padding(top = 4.dp))
            }
            hosts.forEach { h ->
                Row(Modifier.fillMaxWidth().padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text("🌐", fontSize = 15.sp)
                    Spacer(Modifier.width(10.dp))
                    Text(h, style = MaterialTheme.typography.bodyMedium, color = Tokens.text, modifier = Modifier.weight(1f),
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    IconButton(onClick = { onChange(hosts - h) }, enabled = enabled, modifier = Modifier.size(36.dp)) {
                        Icon(Icons.Filled.Close, contentDescription = "Remove $h", tint = Tokens.muted, modifier = Modifier.size(18.dp))
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                ShoutTextField(
                    draft, { draft = it; error = null }, Modifier.weight(1f),
                    placeholder = "Add a site, e.g. moorepark.com.au",
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Done, autoCorrectEnabled = false),
                    keyboardActions = KeyboardActions(onDone = { if (draft.isNotBlank()) add() }),
                    isError = error != null,
                )
                Spacer(Modifier.width(8.dp))
                TextButton(onClick = ::add, enabled = enabled && draft.isNotBlank()) { Text("Add", color = Tokens.accent, fontWeight = FontWeight.SemiBold) }
            }
            error?.let { Text(it, style = MaterialTheme.typography.bodySmall.copy(color = Tokens.bad), modifier = Modifier.padding(top = 4.dp)) }
        }
    }
}

@Composable
private fun SecretRow(s: SecretInfo, live: GroupLive, onDelete: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        Text("🔑", fontSize = 18.sp)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(s.name, style = MaterialTheme.typography.titleSmall.copy(fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace), color = Tokens.text)
            if (s.description.isNotBlank()) Text(s.description, style = MaterialTheme.typography.bodySmall.copy(color = Tokens.text))
            val meta = listOfNotNull(
                live.displayName(s.createdBy)?.let { "added by $it" },
                s.createdAt.takeIf { it > 0 }?.let { Time.dayLabel(it) },
            ).joinToString(" · ")
            if (meta.isNotEmpty()) Text(meta, style = MaterialTheme.typography.bodySmall)
        }
        IconButton(onClick = onDelete, modifier = Modifier.size(40.dp)) {
            Icon(Icons.Filled.Close, contentDescription = "Remove ${s.name}", tint = Tokens.muted, modifier = Modifier.size(18.dp))
        }
    }
}

/** Secret names are `a-z0-9_`: lower-case what's typed and turn spaces and dashes into underscores. */
fun secretName(input: String): String =
    input.lowercase().map { ch -> if (ch == ' ' || ch == '-' || ch == '.') '_' else ch }
        .filter { it in 'a'..'z' || it in '0'..'9' || it == '_' }
        .joinToString("").take(48)

/**
 * "Add a secret": name, description and a masked value. The value lives only in this dialog's
 * memory (never saved state), goes to the server once, and can't be read back.
 */
@Composable
private fun AddSecretDialog(onDismiss: () -> Unit, onSave: (String, String, String, (String?) -> Unit) -> Unit) {
    var name by rememberSaveable { mutableStateOf("") }
    var description by rememberSaveable { mutableStateOf("") }
    var value by remember { mutableStateOf("") } // deliberately not rememberSaveable
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        title = { Text("Add a secret") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("The agent types it for you by name. Nobody, including the agent, can see the value again.",
                    style = MaterialTheme.typography.bodySmall)
                ShoutTextField(
                    name, { name = secretName(it); error = null }, Modifier.fillMaxWidth(),
                    label = "Name", placeholder = "moorepark_member",
                    supporting = "Lower-case letters, numbers and _",
                    keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Ascii),
                )
                ShoutTextField(
                    description, { description = it.take(120) }, Modifier.fillMaxWidth(),
                    label = "What is it? (optional)", placeholder = "Ben's Moore Park member number",
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                )
                OutlinedTextField(
                    value = value, onValueChange = { value = it; error = null },
                    modifier = Modifier.fillMaxWidth(),
                    label = { Text("Value") },
                    singleLine = true,
                    visualTransformation = PasswordVisualTransformation(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false, imeAction = ImeAction.Done),
                    shape = Radius.input,
                    colors = shoutFieldColors(),
                )
                error?.let { ErrorBanner(it) }
            }
        },
        confirmButton = {
            TextButton(
                enabled = !busy && name.isNotBlank() && value.isNotEmpty(),
                onClick = {
                    busy = true
                    onSave(name.trim('_'), value, description.trim()) { err ->
                        busy = false
                        if (err != null) error = err else value = ""
                    }
                },
            ) {
                if (busy) CircularProgressIndicator(Modifier.size(16.dp), color = Tokens.accent, strokeWidth = 2.dp)
                else Text("Save", color = Tokens.accent, fontWeight = FontWeight.SemiBold)
            }
        },
        dismissButton = { TextButton(enabled = !busy, onClick = { value = ""; onDismiss() }) { Text("Cancel") } },
    )
}

private val Weekdays = listOf("Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday")

private fun clock(hour: Int, minute: Int): String {
    val h = if (hour % 12 == 0) 12 else hour % 12
    val ampm = if (hour < 12) "am" else "pm"
    return if (minute == 0) "$h$ampm" else "$h:${"%02d".format(minute)}$ampm"
}

/** "Every day at 7am", "Every Friday at 5:30pm", "Every hour", "Once, Sat 6 Dec, 7:00 am". */
fun describeSchedule(s: TaskSchedule): String {
    val at = s.hour?.let { " at " + clock(it.coerceIn(0, 23), (s.minute ?: 0).coerceIn(0, 59)) } ?: ""
    return when (s.every) {
        "hour" -> if (s.minute != null) "Every hour at :%02d".format(s.minute) else "Every hour"
        "day" -> "Every day$at"
        "week" -> "Every ${s.weekday?.let { Weekdays.getOrNull(((it % 7) + 7) % 7) } ?: "week"}$at"
        "once" -> s.at?.let { "Once, ${Time.full(it)}" } ?: "Once$at"
        else -> s.every.replaceFirstChar { it.uppercase() } + at
    }
}

@Composable
private fun TaskRow(t: AgentTask, live: GroupLive, onCancel: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp, top = 10.dp, bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        Text("⏰", fontSize = 18.sp)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(t.prompt.ifBlank { "(no instruction)" }, style = MaterialTheme.typography.bodyMedium, color = Tokens.text, maxLines = 3, overflow = TextOverflow.Ellipsis)
            val where = t.spaceId?.let { live.space(it) }?.let { "${it.emoji} ${it.name}" }
            Text(listOfNotNull(describeSchedule(t.schedule), where).joinToString(" · "), style = MaterialTheme.typography.bodySmall)
            val now = System.currentTimeMillis()
            val next = t.next?.let { if (it > now) "Next: ${Time.due(it, now)}" else "Running soon" }
            val last = t.lastRun?.let { "last ran ${Time.ago(it, now)}${if (now - it >= 60_000) " ago" else ""}" }
            val by = live.displayName(t.createdBy)?.let { "set by $it" }
            val meta = listOfNotNull(next, last, by).joinToString(" · ")
            if (meta.isNotEmpty()) Text(meta, style = MaterialTheme.typography.bodySmall.copy(color = Tokens.muted, fontSize = 12.sp))
        }
        TextButton(onClick = onCancel) { Text("Cancel", color = Tokens.bad) }
    }
}

private fun triggerLabel(t: String?): String? = when (t?.lowercase()) {
    null, "" -> null
    "mention", "addressed", "message" -> "@mention"
    "ask", "whisper" -> "Private ask"
    "offer" -> "Offer"
    "schedule", "scheduled", "task" -> "Scheduled"
    "approval", "approve", "approved" -> "Approval"
    "react", "reaction", "helpful" -> "Helpful"
    else -> t.replaceFirstChar { it.uppercase() }
}

@Composable
private fun RunCard(run: AgentRun, live: GroupLive) {
    var open by rememberSaveable(run.id, run.at) { mutableStateOf(false) }
    ShoutCard(
        Modifier.fillMaxWidth().padding(vertical = 5.dp).animateContentSize(),
        onClick = if (run.steps.isNotEmpty()) ({ open = !open }) else null,
    ) {
        Column {
            Row(verticalAlignment = Alignment.Top) {
                Column(Modifier.weight(1f)) {
                    Text(run.summary.ifBlank { "Run" }, style = MaterialTheme.typography.bodyMedium, color = Tokens.text)
                    val where = run.spaceId?.let { live.space(it) }?.let { "${it.emoji} ${it.name}" }
                    val by = live.displayName(run.by)
                    val meta = listOfNotNull(
                        triggerLabel(run.trigger), by, where,
                        run.at.takeIf { it > 0 }?.let { Time.ago(it) },
                        if (run.steps.isNotEmpty()) "${run.steps.size} step${if (run.steps.size == 1) "" else "s"}" else null,
                    ).joinToString(" · ")
                    if (meta.isNotEmpty()) Text(meta, style = MaterialTheme.typography.bodySmall)
                }
                if (run.steps.isNotEmpty()) {
                    Icon(if (open) Icons.Filled.KeyboardArrowUp else Icons.Filled.KeyboardArrowDown, contentDescription = null, tint = Tokens.muted)
                }
            }
            if (open) {
                Spacer(Modifier.height(8.dp))
                Column(
                    Modifier.fillMaxWidth().clip(Radius.input).background(Tokens.surface2).padding(10.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    run.steps.forEach { st ->
                        Row(verticalAlignment = Alignment.Top) {
                            Text(if (st.ok) "✓" else "✕", color = if (st.ok) Tokens.good else Tokens.bad, fontWeight = FontWeight.Bold)
                            Spacer(Modifier.width(8.dp))
                            Column {
                                Text(st.tool.replace('_', ' '), style = MaterialTheme.typography.labelMedium, color = Tokens.text)
                                if (st.detail.isNotBlank()) Text(st.detail, style = MaterialTheme.typography.bodySmall)
                            }
                        }
                    }
                }
            }
        }
    }
}

/** Memory notes are strings; tolerate `{text}` / `{note}` objects from other servers. */
private fun memoryText(e: JsonElement): String? =
    (e.str() ?: e.obj()?.let { o -> o["text"].str() ?: o["note"].str() ?: o["content"].str() } ?: e.toString())
        .trim().takeIf { it.isNotEmpty() && it != "null" }

/** Group info entry: "✦ <name>" with the mode underneath. */
@Composable
fun AgentEntryCard(live: GroupLive, onClick: () -> Unit) {
    val a = live.agent
    val name = a?.name?.ifBlank { null } ?: "Shout"
    val sub = when (a?.mode) {
        null -> "The group's agent: settings, vault, schedules"
        "off" -> "Off"
        "quiet" -> "Quiet · answers when someone @mentions it"
        else -> "Helpful · answers, reacts, offers to help"
    }
    ShoutCard(Modifier.fillMaxWidth(), onClick = onClick) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            AgentAvatar(40.dp, a?.emoji)
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text("✦ $name", style = MaterialTheme.typography.titleSmall, color = Tokens.accent)
                Text(sub, style = MaterialTheme.typography.bodySmall)
            }
            Text("›", style = MaterialTheme.typography.titleLarge, color = Tokens.muted, modifier = Modifier.padding(start = 8.dp))
        }
    }
}
