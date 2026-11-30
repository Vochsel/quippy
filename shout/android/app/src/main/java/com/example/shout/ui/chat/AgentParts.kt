package com.example.shout.ui.chat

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
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import com.example.shout.data.AgentInfo
import com.example.shout.data.Card
import com.example.shout.data.CardButton
import com.example.shout.data.Message
import com.example.shout.data.ShoutApi
import com.example.shout.ui.theme.Radius
import com.example.shout.ui.theme.Tokens
import com.example.shout.util.Haptics

/** AGENT.md: the long-press reaction picker. */
val QuickReactions = listOf("👍", "❤️", "😂", "🔥", "⛳", "👏", "🎉")

/** "✦ Shout is browsing moorepark…" for the agent's busy status in [sid], or null. */
fun agentBusyText(agent: AgentInfo?, sid: String): String? {
    val busy = agent?.busy ?: return null
    if (busy.spaceId != sid) return null
    val name = agent.name.ifBlank { "Shout" }
    var t = busy.text.trim()
    if (t.isEmpty()) return "✦ $name is working…"
    if (!t.endsWith("…") && !t.endsWith("...")) t = t.trimEnd('.') + "…"
    if (t.startsWith(name, ignoreCase = true)) return "✦ $t"
    // "Browsing moorepark…" → "browsing moorepark…", but leave "AFL" alone.
    if (t.length > 1 && t[0].isUpperCase() && t[1].isLowerCase()) t = t[0].lowercaseChar() + t.substring(1)
    return "✦ $name is $t"
}

/** One line of a message for previews (peek line, tiles): its text, else its card's title. */
fun Message.previewText(): String = text.ifBlank { card?.title.orEmpty() }

/** Server URLs may be relative; data: URLs are used as they are. */
fun ShoutApi.resolveImage(url: String): String =
    if (url.startsWith("data:") || url.contains("://")) url else absolute(url)

/** The agent's avatar: its emoji (✦ by default) on the orange → amber gradient. */
@Composable
fun AgentAvatar(size: Dp = 36.dp, emoji: String? = null, modifier: Modifier = Modifier) {
    val glyph = emoji?.takeIf { it.isNotBlank() } ?: "✦"
    Box(
        modifier
            .size(size)
            .clip(CircleShape)
            .background(Brush.linearGradient(listOf(Tokens.accent, Tokens.amber))),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            glyph,
            color = Color.White,
            fontWeight = FontWeight.Bold,
            fontSize = (size.value * if (glyph == "✦") 0.5f else 0.46f).sp,
            maxLines = 1,
        )
    }
}

/** Surface fill inside a 1 dp accent → amber gradient border. */
@Composable
fun GradientBorderBox(
    modifier: Modifier = Modifier,
    shape: Shape = Radius.bubble,
    content: @Composable () -> Unit,
) {
    Box(
        modifier
            .clip(shape)
            .background(Brush.linearGradient(listOf(Tokens.accent, Tokens.amber)))
            .padding(1.dp)
            .clip(shape)
            .background(Tokens.surface),
    ) { content() }
}

private fun cardEmoji(type: String) = when (type) {
    "approval" -> "✋"
    "computer" -> "🖥️"
    "task" -> "⏰"
    "offer" -> "💡"
    else -> "📋"
}

/**
 * A card inside a message: type + title, status pill, detail lines (a computer card's step log
 * shows its latest steps), optional screenshot thumbnail, and the site it acts on.
 */
@Composable
fun MessageCard(
    card: Card,
    messageId: String,
    nameOf: (String?) -> String?,
    onOpenImage: (() -> Unit)?,
    imageUrl: String?,
    modifier: Modifier = Modifier,
) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.Top) {
            Text(cardEmoji(card.type), fontSize = 16.sp, modifier = Modifier.padding(top = 1.dp))
            Spacer(Modifier.width(8.dp))
            Text(
                card.title.ifBlank { card.type.replaceFirstChar { it.uppercase() } },
                style = MaterialTheme.typography.titleSmall, color = Tokens.text,
                modifier = Modifier.weight(1f),
            )
            card.status?.takeIf { it.isNotBlank() }?.let {
                Spacer(Modifier.width(8.dp))
                StatusPill(it, nameOf(card.by) ?: card.by)
            }
        }
        if (card.lines.isNotEmpty()) {
            val limit = if (card.type == "computer") 6 else 10
            var all by rememberSaveable(messageId) { mutableStateOf(false) }
            val shown = if (all || card.lines.size <= limit) card.lines
            else if (card.type == "computer") card.lines.takeLast(limit) else card.lines.take(limit)
            val hidden = card.lines.size - shown.size
            if (hidden > 0 && card.type == "computer") MoreLink("Show all ${card.lines.size} steps") { all = true }
            shown.forEach { line ->
                Text(line, style = MaterialTheme.typography.bodySmall.copy(color = Tokens.text.copy(alpha = 0.82f)))
            }
            if (hidden > 0 && card.type != "computer") MoreLink("Show $hidden more") { all = true }
        }
        if (!imageUrl.isNullOrBlank()) {
            AsyncImage(
                model = imageUrl,
                contentDescription = if (card.type == "computer") "Latest screenshot" else "Image",
                contentScale = ContentScale.Crop,
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = 220.dp)
                    .aspectRatio(16f / 10f)
                    .clip(RoundedCornerShape(12.dp))
                    .background(Tokens.surface2)
                    .border(1.dp, Tokens.border, RoundedCornerShape(12.dp))
                    .then(if (onOpenImage != null) Modifier.clickable(onClick = onOpenImage) else Modifier),
            )
        }
        card.site?.takeIf { it.isNotBlank() }?.let { site ->
            Text(
                if (card.type == "approval") "🔒 Will act on $site" else "🌐 $site",
                style = MaterialTheme.typography.labelMedium,
                color = if (card.type == "approval") Tokens.text else Tokens.muted,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun MoreLink(text: String, onClick: () -> Unit) {
    Text(
        text, style = MaterialTheme.typography.labelMedium, color = Tokens.accent,
        modifier = Modifier.clip(Radius.capsule).clickable(onClick = onClick).padding(vertical = 2.dp),
    )
}

/** Pending / Approved by Ben / Declined / Expired / Running / Done / Failed. */
@Composable
fun StatusPill(status: String, by: String?) {
    val who = by?.takeIf { it.isNotBlank() }
    val (label, color) = when (status) {
        "pending" -> "Pending" to Tokens.accent
        "approved" -> (if (who != null) "Approved by $who" else "Approved") to Tokens.good
        "declined" -> (if (who != null) "Declined by $who" else "Declined") to Tokens.bad
        "expired" -> "Expired" to Tokens.muted
        "running" -> "Running" to Tokens.accent
        "done" -> "Done" to Tokens.good
        "failed" -> "Failed" to Tokens.bad
        else -> status.replaceFirstChar { it.uppercase() } to Tokens.muted
    }
    Row(
        Modifier
            .clip(Radius.capsule)
            .background(color.copy(alpha = 0.13f))
            .padding(horizontal = 9.dp, vertical = 3.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (status == "running") {
            CircularProgressIndicator(Modifier.size(10.dp), color = color, strokeWidth = 1.5.dp)
            Spacer(Modifier.width(5.dp))
        }
        Text(label, color = color, style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}

/** A card's buttons in a row; primary = accent fill. Disabled unless [active]. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun CardButtons(
    buttons: List<CardButton>,
    active: Boolean,
    pressing: (CardButton) -> Boolean,
    onPress: (CardButton) -> Unit,
    modifier: Modifier = Modifier,
) {
    val view = LocalView.current
    val anyPressing = buttons.any(pressing)
    FlowRow(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        buttons.forEach { b ->
            val busy = pressing(b)
            val enabled = active && !anyPressing
            val (bg, fg, border) = when (b.style) {
                "primary" -> Triple(Tokens.accent, Tokens.accentText, Tokens.accent)
                "danger" -> Triple(Tokens.surface, Tokens.bad, Tokens.bad.copy(alpha = 0.55f))
                else -> Triple(Tokens.surface2, Tokens.text, Tokens.border)
            }
            Box(
                Modifier
                    .alpha(if (enabled || busy) 1f else 0.45f)
                    .heightIn(min = 38.dp)
                    .clip(Radius.capsule)
                    .background(bg)
                    .border(1.dp, border, Radius.capsule)
                    .clickable(enabled = enabled) { Haptics.light(view); onPress(b) }
                    .padding(horizontal = 16.dp, vertical = 8.dp),
                contentAlignment = Alignment.Center,
            ) {
                if (busy) CircularProgressIndicator(Modifier.size(16.dp), color = fg, strokeWidth = 2.dp)
                else Text(b.label.ifBlank { b.id }, color = fg, style = MaterialTheme.typography.labelLarge.copy(fontSize = 15.sp), maxLines = 1)
            }
        }
    }
}

/** Reaction pills under a bubble: "⛳ 2", highlighted when one of them is mine. Tap toggles mine. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ReactionPills(
    reactions: Map<String, List<String>>,
    meId: String?,
    onToggle: ((String) -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val shown = reactions.filterValues { it.isNotEmpty() }
    if (shown.isEmpty()) return
    val view = LocalView.current
    FlowRow(modifier, horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        shown.forEach { (emoji, who) ->
            val mine = meId != null && meId in who
            Row(
                Modifier
                    .clip(Radius.capsule)
                    .background(if (mine) Tokens.accent.copy(alpha = 0.14f) else Tokens.surface)
                    .border(1.dp, if (mine) Tokens.accent.copy(alpha = 0.7f) else Tokens.border, Radius.capsule)
                    .then(if (onToggle != null) Modifier.clickable { Haptics.light(view); onToggle(emoji) } else Modifier)
                    .padding(horizontal = 8.dp, vertical = 3.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(emoji, fontSize = 14.sp)
                Spacer(Modifier.width(4.dp))
                Text(
                    who.size.toString(), style = MaterialTheme.typography.labelMedium,
                    color = if (mine) Tokens.accent else Tokens.muted, fontWeight = FontWeight.SemiBold,
                )
            }
        }
    }
}

/** The long-press picker: 👍 ❤️ 😂 🔥 ⛳ 👏 🎉, with mine highlighted. */
@Composable
fun ReactionPicker(mine: Set<String>, onPick: (String) -> Unit, modifier: Modifier = Modifier) {
    val view = LocalView.current
    Surface(
        modifier.padding(vertical = 4.dp),
        shape = Radius.capsule, color = Tokens.surface, shadowElevation = 6.dp,
        border = androidx.compose.foundation.BorderStroke(1.dp, Tokens.border),
    ) {
        Row(Modifier.padding(horizontal = 4.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
            QuickReactions.forEach { e ->
                Box(
                    Modifier
                        .size(40.dp)
                        .clip(CircleShape)
                        .background(if (e in mine) Tokens.accent.copy(alpha = 0.16f) else Color.Transparent)
                        .clickable { Haptics.light(view); onPick(e) },
                    contentAlignment = Alignment.Center,
                ) { Text(e, fontSize = 22.sp) }
            }
        }
    }
}

/** "✦ Shout is browsing moorepark…", gently pulsing, where the typing line goes. */
@Composable
fun AgentBusyLine(text: String) {
    val t = rememberInfiniteTransition(label = "busy")
    val a by t.animateFloat(0.5f, 1f, infiniteRepeatable(tween(900), RepeatMode.Reverse), label = "alpha")
    Text(
        text,
        style = MaterialTheme.typography.bodySmall,
        color = Tokens.accent,
        fontWeight = FontWeight.Medium,
        maxLines = 2, overflow = TextOverflow.Ellipsis,
        modifier = Modifier.padding(horizontal = 20.dp, vertical = 6.dp).alpha(a),
    )
}
