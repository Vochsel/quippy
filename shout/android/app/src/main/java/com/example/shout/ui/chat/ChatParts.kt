package com.example.shout.ui.chat

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import com.example.shout.ui.components.Avatar
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.shout.data.Space
import com.example.shout.data.Tool
import com.example.shout.ui.theme.Radius
import com.example.shout.ui.theme.Tokens
import com.example.shout.util.Haptics
import com.example.shout.util.describeParams
import com.example.shout.util.toolIconEmoji

/** DESIGN.md: tools with `chip: true`, else the first three non-system tools. */
fun chipTools(tools: List<Tool>): List<Tool> {
    val visible = tools.filter { !it.system }
    val chips = visible.filter { it.chip }
    return chips.ifEmpty { visible.take(3) }
}

@Composable
fun ActionChips(tools: List<Tool>, onTool: (Tool) -> Unit, modifier: Modifier = Modifier) {
    if (tools.isEmpty()) return
    val view = LocalView.current
    LazyRow(
        modifier.fillMaxWidth(),
        contentPadding = PaddingValues(horizontal = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        items(tools, key = { it.name }) { t ->
            Row(
                Modifier
                    .clip(Radius.capsule)
                    .background(Tokens.surface)
                    .border(1.dp, Tokens.border, Radius.capsule)
                    .clickable { Haptics.light(view); onTool(t) }
                    .padding(horizontal = 12.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(toolIconEmoji(t.icon), fontSize = 14.sp)
                Spacer(Modifier.width(6.dp))
                Text(t.displayTitle, style = MaterialTheme.typography.labelMedium, color = Tokens.text, maxLines = 1)
            }
        }
    }
}

/**
 * Composer: ＋ (photo/video), text field, ✦ private-ask toggle, send.
 * With ✦ on the field tints, the placeholder reads "Ask Shout privately…" and send becomes Ask.
 */
@Composable
fun Composer(
    text: String,
    onText: (String) -> Unit,
    askMode: Boolean,
    onToggleAsk: () -> Unit,
    onSend: () -> Unit,
    onAttach: () -> Unit,
    modifier: Modifier = Modifier,
    placeholder: String = "Message",
    onFocus: (() -> Unit)? = null,
    mentions: List<MentionCandidate> = emptyList(),
    onMentionsShown: () -> Unit = {},
    agentName: String = "Shout",
) {
    val view = LocalView.current
    // Local TextFieldValue so we own the cursor: external changes (sent, command picked) put it at the
    // end; picking a mention puts it right after the inserted "@Name ".
    var local by remember { mutableStateOf(TextFieldValue(text, TextRange(text.length))) }
    val value = if (local.text == text) local else TextFieldValue(text, TextRange(text.length))
    val token = if (askMode || text.startsWith("/")) null else mentionToken(value)
    val suggestions = remember(token, mentions) {
        if (token == null) emptyList() else {
            val q = token.query.lowercase()
            mentions.filter { q.isEmpty() || it.name.lowercase().startsWith(q) || it.name.lowercase().split(' ').any { w -> w.startsWith(q) } }
                .take(6)
        }
    }
    LaunchedEffect(suggestions.isNotEmpty()) { if (suggestions.isNotEmpty()) onMentionsShown() }

    Column(modifier.fillMaxWidth()) {
        if (token != null && suggestions.isNotEmpty()) {
            MentionList(suggestions, onPick = { c ->
                val before = value.text.substring(0, token.start)
                val after = value.text.substring(value.selection.end)
                val insert = "@" + c.name + if (after.firstOrNull()?.isWhitespace() == true) "" else " "
                val next = before + insert + after
                val cursor = before.length + insert.length + if (after.firstOrNull()?.isWhitespace() == true) 1 else 0
                local = TextFieldValue(next, TextRange(cursor.coerceAtMost(next.length)))
                Haptics.light(view)
                onText(next)
            })
        }
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp),
            verticalAlignment = Alignment.Bottom,
        ) {
            IconButton(onClick = onAttach, modifier = Modifier.size(44.dp)) {
                Icon(Icons.Filled.Add, contentDescription = "Attach photo or video", tint = Tokens.muted)
            }
            val fieldBg = if (askMode) Tokens.accent.copy(alpha = 0.08f) else Tokens.surface2
            BasicTextField(
                value = value,
                onValueChange = { v ->
                    local = v
                    if (v.text != text) onText(v.text)
                },
                textStyle = MaterialTheme.typography.bodyLarge.copy(color = Tokens.text),
                cursorBrush = SolidColor(Tokens.accent),
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                maxLines = 6,
                modifier = Modifier
                    .weight(1f)
                    .heightIn(min = 44.dp)
                    .then(if (onFocus != null) Modifier.onFocusGained(onFocus) else Modifier),
                decorationBox = { inner ->
                    Row(
                        Modifier
                            .clip(RoundedCornerShapeInput)
                            .background(fieldBg)
                            .then(if (askMode) Modifier.border(1.dp, Tokens.accent.copy(alpha = 0.35f), RoundedCornerShapeInput) else Modifier)
                            .padding(start = 14.dp, end = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(Modifier.weight(1f).padding(vertical = 11.dp)) {
                            if (text.isEmpty()) {
                                Text(
                                    if (askMode) "Ask $agentName privately…" else placeholder,
                                    style = MaterialTheme.typography.bodyLarge,
                                    color = if (askMode) Tokens.accent.copy(alpha = 0.7f) else Tokens.muted,
                                    maxLines = 1,
                                )
                            }
                            inner()
                        }
                        // ✦ toggle
                        Box(
                            Modifier
                                .size(36.dp)
                                .clip(CircleShape)
                                .background(if (askMode) Tokens.accent else androidx.compose.ui.graphics.Color.Transparent)
                                .clickable { Haptics.light(view); onToggleAsk() },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text("✦", fontSize = 18.sp, color = if (askMode) Tokens.accentText else Tokens.accent, fontWeight = FontWeight.Bold)
                        }
                    }
                },
            )
            Spacer(Modifier.width(6.dp))
            val canSend = text.isNotBlank()
            if (askMode) {
                Box(
                    Modifier
                        .height(44.dp)
                        .clip(Radius.capsule)
                        .background(if (canSend) Tokens.accent else Tokens.accent.copy(alpha = 0.35f))
                        .clickable(enabled = canSend) { onSend() }
                        .padding(horizontal = 18.dp),
                    contentAlignment = Alignment.Center,
                ) { Text("Ask", color = Tokens.accentText, style = MaterialTheme.typography.labelLarge) }
            } else {
                Box(
                    Modifier
                        .size(44.dp)
                        .clip(CircleShape)
                        .background(if (canSend) Tokens.accent else Tokens.surface2)
                        .clickable(enabled = canSend) { onSend() },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.AutoMirrored.Filled.Send, contentDescription = "Send",
                        tint = if (canSend) Tokens.accentText else Tokens.muted, modifier = Modifier.size(20.dp))
                }
            }
        }
    }
}

/** Someone the composer can @mention. The agent comes first. */
data class MentionCandidate(
    val id: String,
    val name: String,
    val color: String?,
    val avatarUrl: String?,
    val isAgent: Boolean = false,
    val emoji: String? = null,
)

/** An `@query` being typed: [start] is the index of the `@`. */
data class MentionToken(val start: Int, val query: String)

/** The `@word` right before the cursor, if the cursor is at the end of one. */
fun mentionToken(v: TextFieldValue): MentionToken? {
    if (!v.selection.collapsed) return null
    val cursor = v.selection.end.coerceIn(0, v.text.length)
    val head = v.text.substring(0, cursor)
    val at = head.lastIndexOf('@')
    if (at < 0) return null
    if (at > 0 && !head[at - 1].isWhitespace()) return null
    val q = head.substring(at + 1)
    if (q.length > 24 || q.any { it.isWhitespace() || it == '@' }) return null
    return MentionToken(at, q)
}

@Composable
private fun MentionList(items: List<MentionCandidate>, onPick: (MentionCandidate) -> Unit) {
    Surface(
        Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp),
        shape = Radius.card, color = Tokens.surface, shadowElevation = 6.dp,
        border = androidx.compose.foundation.BorderStroke(1.dp, Tokens.border),
    ) {
        LazyColumn(Modifier.heightIn(max = 240.dp)) {
            items(items, key = { it.id }) { c ->
                Row(
                    Modifier.fillMaxWidth().clickable { onPick(c) }.padding(horizontal = 14.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (c.isAgent) AgentAvatar(30.dp, c.emoji) else Avatar(c.name, c.color, c.avatarUrl, 30.dp)
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text(c.name, style = MaterialTheme.typography.titleSmall, color = if (c.isAgent) Tokens.accent else Tokens.text, maxLines = 1)
                        if (c.isAgent) Text("The group's agent · it answers here", style = MaterialTheme.typography.bodySmall, maxLines = 1)
                    }
                }
            }
        }
    }
}

private val RoundedCornerShapeInput = androidx.compose.foundation.shape.RoundedCornerShape(22.dp)

private fun Modifier.onFocusGained(f: () -> Unit): Modifier = onFocusChanged { if (it.isFocused) f() }

/** One entry in the `/` picker. */
data class CommandItem(val space: Space, val tool: Tool)

/**
 * The `/` command list: the space's tools (in the lounge, every space's tools grouped by space),
 * filtered by what's typed after the slash.
 */
@Composable
fun CommandPicker(items: List<CommandItem>, query: String, onPick: (CommandItem) -> Unit, onClose: () -> Unit, modifier: Modifier = Modifier) {
    val q = query.trim().lowercase()
    val filtered = items.filter {
        q.isEmpty() || it.tool.name.lowercase().contains(q) || it.tool.displayTitle.lowercase().contains(q) ||
            it.space.name.lowercase().contains(q)
    }
    Surface(
        modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp),
        shape = Radius.card, color = Tokens.surface, shadowElevation = 6.dp,
        border = androidx.compose.foundation.BorderStroke(1.dp, Tokens.border),
    ) {
        Column {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp, top = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("Actions", style = MaterialTheme.typography.titleSmall, color = Tokens.text, modifier = Modifier.weight(1f))
                IconButton(onClick = onClose) { Icon(Icons.Filled.Close, contentDescription = "Close", tint = Tokens.muted) }
            }
            if (filtered.isEmpty()) {
                Text(
                    if (items.isEmpty()) "No actions here yet. Spaces with an app have actions." else "No action matches “/$query”.",
                    style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(16.dp),
                )
            } else {
                val grouped = filtered.groupBy { it.space.id }
                val multi = grouped.size > 1 || items.map { it.space.id }.distinct().size > 1
                LazyColumn(Modifier.heightIn(max = 280.dp)) {
                    grouped.forEach { (_, list) ->
                        if (multi) item(key = "h-" + list[0].space.id) {
                            Text("${list[0].space.emoji} ${list[0].space.name}", style = MaterialTheme.typography.labelMedium,
                                color = Tokens.muted, modifier = Modifier.padding(start = 16.dp, top = 8.dp, bottom = 2.dp))
                        }
                        items(list, key = { it.space.id + "/" + it.tool.name }) { item ->
                            Row(
                                Modifier.fillMaxWidth().clickable { onPick(item) }.padding(horizontal = 16.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(toolIconEmoji(item.tool.icon), fontSize = 18.sp)
                                Spacer(Modifier.width(12.dp))
                                Column(Modifier.weight(1f)) {
                                    Text("/${item.tool.name}", style = MaterialTheme.typography.titleSmall, color = Tokens.text)
                                    val sub = item.tool.displayTitle + if (item.tool.description.isNotBlank()) " — " + item.tool.description else ""
                                    Text(sub, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/**
 * "✦ Only you can see this": shimmer while thinking, then the reply and any actions taken
 * (✓/✕), with Share to chat and Dismiss.
 */
@Composable
fun WhisperCard(
    state: WhisperUi,
    toolTitle: (String) -> String,
    nameOf: (String) -> String?,
    onShare: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    agentName: String = "Shout",
) {
    Surface(
        modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp),
        shape = Radius.card, color = Tokens.surface, shadowElevation = 8.dp,
    ) {
        Box(
            Modifier
                .clip(Radius.card)
                .background(Brush.linearGradient(listOf(Tokens.accent, Tokens.amber)))
                .padding(1.dp)
                .clip(Radius.card)
                .background(Tokens.surface),
        ) {
            Column(Modifier.padding(16.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("✦ Only you can see this", style = MaterialTheme.typography.labelMedium, color = Tokens.accent,
                        fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                    if (state !is WhisperUi.Thinking) {
                        Icon(Icons.Filled.Close, contentDescription = "Dismiss", tint = Tokens.muted,
                            modifier = Modifier.size(20.dp).clip(CircleShape).clickable(onClick = onDismiss))
                    }
                }
                Spacer(Modifier.height(6.dp))
                Text("“${state.question}”", style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Spacer(Modifier.height(10.dp))
                when (state) {
                    is WhisperUi.Thinking -> {
                        Shimmer()
                        Spacer(Modifier.height(8.dp))
                        Text("$agentName is thinking…", style = MaterialTheme.typography.bodySmall, color = Tokens.muted)
                    }
                    is WhisperUi.Failed -> {
                        Text(state.error, color = Tokens.bad, style = MaterialTheme.typography.bodyMedium)
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                            TextButton(onClick = onDismiss) { Text("Dismiss", color = Tokens.muted) }
                        }
                    }
                    is WhisperUi.Ready -> {
                        Column(Modifier.heightIn(max = 260.dp).verticalScroll(rememberScrollState())) {
                            Text(state.whisper.text, style = MaterialTheme.typography.bodyMedium, color = Tokens.text)
                            if (state.whisper.actions.isNotEmpty()) {
                                Spacer(Modifier.height(10.dp))
                                HorizontalDivider(color = Tokens.border)
                                state.whisper.actions.forEach { a ->
                                    val p = describeParams(a.params, nameOf)
                                    Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.Top) {
                                        Text(if (a.ok) "✓" else "✕", color = if (a.ok) Tokens.good else Tokens.bad, fontWeight = FontWeight.Bold)
                                        Spacer(Modifier.width(8.dp))
                                        Column {
                                            Text(toolTitle(a.name) + if (p.isNotEmpty()) " · $p" else "",
                                                style = MaterialTheme.typography.bodyMedium, color = Tokens.text)
                                            a.error?.let { Text(it, style = MaterialTheme.typography.bodySmall.copy(color = Tokens.bad)) }
                                        }
                                    }
                                }
                            }
                        }
                        Spacer(Modifier.height(12.dp))
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
                            TextButton(onClick = onDismiss, enabled = !state.sharing) { Text("Dismiss", color = Tokens.muted) }
                            Box(
                                Modifier
                                    .clip(Radius.capsule)
                                    .background(Tokens.accent)
                                    .clickable(enabled = !state.sharing, onClick = onShare)
                                    .padding(horizontal = 16.dp, vertical = 10.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                if (state.sharing) CircularProgressIndicator(Modifier.size(16.dp), color = Tokens.accentText, strokeWidth = 2.dp)
                                else Text("Share to chat", color = Tokens.accentText, style = MaterialTheme.typography.labelLarge)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun Shimmer() {
    val t = rememberInfiniteTransition(label = "shimmer")
    val x by t.animateFloat(0f, 1f, infiniteRepeatable(tween(1100, easing = LinearEasing), RepeatMode.Restart), label = "x")
    val base = Tokens.surface2
    val hi = Tokens.accent.copy(alpha = 0.18f)
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        listOf(1f, 0.85f, 0.6f).forEach { w ->
            Box(
                Modifier
                    .fillMaxWidth(w)
                    .height(12.dp)
                    .clip(Radius.capsule)
                    .background(
                        Brush.linearGradient(
                            colors = listOf(base, hi, base),
                            start = Offset(x * 900f - 300f, 0f),
                            end = Offset(x * 900f, 0f),
                        ),
                    ),
            )
        }
    }
}
