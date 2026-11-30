package com.example.shout.ui.group

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.example.shout.data.GroupLive
import com.example.shout.ui.LocalContainer
import com.example.shout.ui.agent.AgentEntryCard
import com.example.shout.ui.components.Avatar
import com.example.shout.ui.components.Dot
import com.example.shout.ui.components.LocalToaster
import com.example.shout.ui.components.ShoutCard
import com.example.shout.ui.components.ShoutTextField
import com.example.shout.ui.theme.Tokens
import com.example.shout.ui.welcome.InviteCard
import kotlinx.coroutines.launch
import java.time.ZoneId

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GroupInfoScreen(gid: String, onBack: () -> Unit, onLeft: () -> Unit, onAgent: () -> Unit = {}) {
    val c = LocalContainer.current
    val vm: GroupViewModel = viewModel(key = "group-$gid") { GroupViewModel(c, gid) }
    val live by vm.live.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    val toaster = LocalToaster.current
    var editing by remember { mutableStateOf(false) }
    var pickingTz by remember { mutableStateOf(false) }
    var confirmLeave by remember { mutableStateOf(false) }

    Scaffold(
        containerColor = Tokens.bg,
        topBar = {
            TopAppBar(
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Tokens.bg),
                navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Tokens.text) } },
                title = { Text("Group info", color = Tokens.text) },
            )
        },
    ) { pad ->
        val g = live.group
        LazyColumn(
            Modifier.fillMaxSize().padding(top = pad.calculateTopPadding()).navigationBarsPadding(),
            contentPadding = PaddingValues(16.dp),
        ) {
            item {
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(bottom = 16.dp)) {
                    Text(g?.emoji ?: "💬", style = MaterialTheme.typography.displayLarge.copy(fontSize = MaterialTheme.typography.headlineLarge.fontSize * 1.4f))
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text(g?.name ?: "", style = MaterialTheme.typography.headlineMedium, color = Tokens.text)
                        Text("${live.members.size} members · ${live.online.size} online", style = MaterialTheme.typography.bodySmall)
                    }
                    IconButton(onClick = { editing = true }) { Icon(Icons.Filled.Edit, "Edit", tint = Tokens.muted) }
                }
            }
            if (g != null) item {
                InviteCard(g.name, g.inviteCode, c.api.baseUrl)
                Spacer(Modifier.height(20.dp))
            }
            // AGENT.md: Group info → "✦ <name>" opens the agent's settings.
            if (live.loaded) item {
                AgentEntryCard(live, onClick = onAgent)
                Spacer(Modifier.height(20.dp))
            }
            item { Text("Members", style = MaterialTheme.typography.titleLarge, color = Tokens.text, modifier = Modifier.padding(bottom = 8.dp)) }
            item {
                ShoutCard(Modifier.fillMaxWidth(), padding = PaddingValues(vertical = 4.dp)) {
                    Column {
                        val sorted = live.members.sortedWith(compareByDescending<com.example.shout.data.Member> { it.id in live.online }.thenBy { it.name.lowercase() })
                        sorted.forEachIndexed { i, m ->
                            if (i > 0) HorizontalDivider(color = Tokens.border, modifier = Modifier.padding(start = 64.dp))
                            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                                Box {
                                    Avatar(m.name, m.color, m.avatarUrl, 36.dp)
                                    if (m.id in live.online) {
                                        Box(Modifier.align(Alignment.BottomEnd).clip(CircleShape).background(Tokens.surface).padding(2.dp)) {
                                            Dot(Tokens.good, 9.dp)
                                        }
                                    }
                                }
                                Spacer(Modifier.width(12.dp))
                                Column(Modifier.weight(1f)) {
                                    Text(m.name + if (m.id == live.me?.id) " (you)" else "", style = MaterialTheme.typography.bodyLarge, color = Tokens.text)
                                    Text(if (m.id in live.online) "Online" else "Away", style = MaterialTheme.typography.bodySmall)
                                }
                                if (m.role == "owner") Text("Owner", style = MaterialTheme.typography.labelMedium, color = Tokens.accent)
                            }
                        }
                    }
                }
                Spacer(Modifier.height(20.dp))
            }
            item {
                ShoutCard(Modifier.fillMaxWidth(), onClick = { pickingTz = true }) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("Time zone", style = MaterialTheme.typography.titleSmall, color = Tokens.text)
                            Text("Used by spaces for reminders and due times", style = MaterialTheme.typography.bodySmall)
                        }
                        Text(g?.tz ?: "", color = Tokens.accent, style = MaterialTheme.typography.labelLarge)
                    }
                }
                Spacer(Modifier.height(12.dp))
            }
            item {
                ShoutCard(Modifier.fillMaxWidth(), onClick = { confirmLeave = true }) {
                    Text("Leave group", color = Tokens.bad, style = MaterialTheme.typography.titleSmall)
                }
            }
        }
    }

    if (editing) EditGroupDialog(live, onDismiss = { editing = false }) { name, emoji ->
        scope.launch {
            runCatching { c.api.updateGroup(gid, name = name, emoji = emoji) }
                .onSuccess { editing = false }
                .onFailure { toaster.show(it.message ?: "Couldn't save", error = true) }
        }
    }

    if (pickingTz) TimeZoneDialog(current = live.group?.tz, onDismiss = { pickingTz = false }) { tz ->
        pickingTz = false
        scope.launch {
            runCatching { c.api.updateGroup(gid, tz = tz) }
                .onSuccess { toaster.show("Time zone set to $tz") }
                .onFailure { toaster.show(it.message ?: "Couldn't change time zone", error = true) }
        }
    }

    if (confirmLeave) AlertDialog(
        onDismissRequest = { confirmLeave = false },
        title = { Text("Leave ${live.group?.name ?: "group"}?") },
        text = { Text("You'll need a new invite to get back in.") },
        confirmButton = {
            TextButton(onClick = {
                confirmLeave = false
                scope.launch {
                    runCatching { c.api.leaveGroup(gid) }
                        .onSuccess { onLeft() }
                        .onFailure { e ->
                            val code = (e as? com.example.shout.data.ShoutException)?.code
                            toaster.show(if (code == 404 || code == 405) "This server doesn't support leaving yet" else e.message ?: "Couldn't leave", error = true)
                        }
                }
            }) { Text("Leave", color = Tokens.bad) }
        },
        dismissButton = { TextButton(onClick = { confirmLeave = false }) { Text("Stay") } },
    )
}

@Composable
private fun EditGroupDialog(live: GroupLive, onDismiss: () -> Unit, onSave: (String, String) -> Unit) {
    var name by remember { mutableStateOf(live.group?.name ?: "") }
    var emoji by remember { mutableStateOf(live.group?.emoji ?: "") }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Edit group") },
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

@Composable
private fun TimeZoneDialog(current: String?, onDismiss: () -> Unit, onPick: (String) -> Unit) {
    var q by remember { mutableStateOf("") }
    val all = remember { ZoneId.getAvailableZoneIds().filter { it.contains('/') && !it.startsWith("Etc/") && !it.startsWith("SystemV/") }.sorted() }
    val device = remember { ZoneId.systemDefault().id }
    val shown = remember(q) {
        val f = if (q.isBlank()) all else all.filter { it.contains(q.trim().replace(' ', '_'), ignoreCase = true) }
        (listOf(device) + f).distinct()
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Time zone") },
        text = {
            Column {
                ShoutTextField(q, { q = it }, Modifier.fillMaxWidth(), placeholder = "Search, e.g. Sydney")
                Spacer(Modifier.height(8.dp))
                LazyColumn(Modifier.heightIn(max = 360.dp)) {
                    items(shown, key = { it }) { tz ->
                        Row(
                            Modifier.fillMaxWidth().clip(MaterialTheme.shapes.small).clickable { onPick(tz) }.padding(vertical = 10.dp, horizontal = 4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(tz.replace('_', ' '), modifier = Modifier.weight(1f), color = if (tz == current) Tokens.accent else Tokens.text)
                            if (tz == device) Text("This phone", style = MaterialTheme.typography.labelSmall, color = Tokens.muted)
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text("Close") } },
    )
}
