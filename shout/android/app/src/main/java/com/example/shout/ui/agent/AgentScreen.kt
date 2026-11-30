package com.example.shout.ui.agent

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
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
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.shout.data.Tool
import com.example.shout.ui.LocalContainer
import com.example.shout.ui.components.ErrorBanner
import com.example.shout.ui.components.ShoutCard
import com.example.shout.ui.theme.Radius
import com.example.shout.ui.theme.Tokens
import com.example.shout.util.Share
import com.example.shout.util.prettyJson
import com.example.shout.util.toolIconEmoji

/** "Use with an agent": MCP endpoint, token, the Claude Code command, and this space's tools with schemas. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AgentScreen(gid: String, sid: String, onBack: () -> Unit) {
    val c = LocalContainer.current
    val ctx = LocalContext.current
    val base = c.api.baseUrl
    val token = c.session.token.orEmpty()
    val mcp = "$base/mcp"
    val command = "claude mcp add --transport http shout $mcp --header \"Authorization: Bearer $token\""
    var reveal by remember { mutableStateOf(false) }
    var tools by remember { mutableStateOf<List<Tool>?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var spaceName by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(gid, sid) {
        runCatching { c.api.tools(gid, sid) }
            .onSuccess { tools = it.tools }
            .onFailure { error = it.message }
        spaceName = c.hub.peek(gid)?.live?.value?.space(sid)?.let { "${it.emoji} ${it.name}" }
    }

    Scaffold(
        containerColor = Tokens.bg,
        topBar = {
            TopAppBar(
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Tokens.bg),
                navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Tokens.text) } },
                title = { Text("Use with an agent", color = Tokens.text) },
            )
        },
    ) { pad ->
        LazyColumn(
            Modifier.fillMaxSize().padding(top = pad.calculateTopPadding()).navigationBarsPadding(),
            contentPadding = PaddingValues(16.dp),
        ) {
            item {
                Text(
                    "Everything you can do in ${spaceName ?: "this space"} is an action, so agents can do it too — over MCP or plain HTTP.",
                    style = MaterialTheme.typography.bodyMedium, color = Tokens.muted,
                )
                Spacer(Modifier.height(16.dp))
                CopyRow("MCP endpoint", mcp, mcp)
                Spacer(Modifier.height(10.dp))
                CopyRow(
                    "Your token",
                    if (reveal || token.length <= 8) token else "•".repeat(12) + token.takeLast(4),
                    token,
                    extra = { TextButton(onClick = { reveal = !reveal }) { Text(if (reveal) "Hide" else "Show", color = Tokens.accent) } },
                )
                Spacer(Modifier.height(10.dp))
                CopyRow("Claude Code", command.replace(token, if (reveal) token else "•••• (your token)"), command, mono = true)
                Spacer(Modifier.height(6.dp))
                Text("Anyone with your token can act as you. There's no account recovery in this test build.",
                    style = MaterialTheme.typography.bodySmall)
                Spacer(Modifier.height(16.dp))
                Text("HTTP", style = MaterialTheme.typography.titleMedium, color = Tokens.text)
                Spacer(Modifier.height(6.dp))
                CopyRow("Tools", "GET $base/api/groups/$gid/spaces/$sid/tools", "$base/api/groups/$gid/spaces/$sid/tools", mono = true)
                Spacer(Modifier.height(10.dp))
                CopyRow("Run an action", "POST $base/api/groups/$gid/spaces/$sid/act", "$base/api/groups/$gid/spaces/$sid/act", mono = true)
                Spacer(Modifier.height(20.dp))
                Text("This space's tools", style = MaterialTheme.typography.titleLarge, color = Tokens.text)
                Spacer(Modifier.height(8.dp))
                error?.let { ErrorBanner(it) }
                if (tools == null && error == null) CircularProgressIndicator(color = Tokens.accent)
                if (tools?.isEmpty() == true) Text("No tools — this space is just chat. Agents can still read and send messages.",
                    style = MaterialTheme.typography.bodySmall)
            }
            items(tools.orEmpty(), key = { it.name }) { t -> ToolCard(t) }
        }
    }
}

@Composable
private fun CopyRow(label: String, shown: String, copy: String, mono: Boolean = false, extra: (@Composable () -> Unit)? = null) {
    val ctx = LocalContext.current
    ShoutCard(Modifier.fillMaxWidth(), padding = PaddingValues(start = 14.dp, end = 6.dp, top = 10.dp, bottom = 10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(label, style = MaterialTheme.typography.labelMedium, color = Tokens.muted)
                Text(shown, style = if (mono) MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace, color = Tokens.text) else MaterialTheme.typography.bodyMedium,
                    color = Tokens.text)
            }
            extra?.invoke()
            TextButton(onClick = { Share.copy(ctx, label, copy, "$label copied") }) { Text("Copy", color = Tokens.accent) }
        }
    }
}

@Composable
private fun ToolCard(t: Tool) {
    var open by remember { mutableStateOf(false) }
    ShoutCard(Modifier.fillMaxWidth().padding(vertical = 5.dp).animateContentSize(), onClick = { open = !open }) {
        Column {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(toolIconEmoji(t.icon), fontSize = 18.sp)
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text(t.name + if (t.system) "  · system" else "", style = MaterialTheme.typography.titleSmall.copy(fontFamily = FontFamily.Monospace), color = Tokens.text)
                    Text(t.displayTitle + if (t.description.isNotBlank()) " — ${t.description}" else "", style = MaterialTheme.typography.bodySmall)
                }
                Icon(if (open) Icons.Filled.KeyboardArrowUp else Icons.Filled.KeyboardArrowDown, contentDescription = null, tint = Tokens.muted)
            }
            if (open) {
                Spacer(Modifier.height(10.dp))
                Text(
                    prettyJson(t.params),
                    style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace, color = Tokens.text, fontSize = 12.sp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(Radius.input)
                        .background(Tokens.surface2)
                        .horizontalScroll(rememberScrollState())
                        .padding(12.dp),
                )
            }
        }
    }
}
