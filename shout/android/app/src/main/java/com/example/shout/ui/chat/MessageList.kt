package com.example.shout.ui.chat

import android.net.Uri
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SmallFloatingActionButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import com.example.shout.data.AgentInfo
import com.example.shout.data.Media
import com.example.shout.data.Member
import com.example.shout.data.Message
import com.example.shout.ui.media.ImageViewerDialog
import com.example.shout.ui.LocalContainer
import com.example.shout.ui.components.Avatar
import com.example.shout.ui.theme.Radius
import com.example.shout.ui.theme.Tokens
import com.example.shout.util.Haptics
import com.example.shout.util.Time
import com.example.shout.util.VideoThumbs
import com.example.shout.util.parseHexColor
import kotlinx.coroutines.launch

// ---- rows ----

sealed interface ChatRow {
    val key: String
}

data class DayRow(override val key: String, val label: String) : ChatRow
data class BubbleRow(
    override val key: String,
    val msg: Message,
    val mine: Boolean,
    val firstOfRun: Boolean,
    val lastOfRun: Boolean,
) : ChatRow
data class EventRow(override val key: String, val msg: Message) : ChatRow
data class AiRow(override val key: String, val msg: Message) : ChatRow
/** AGENT.md: a message posted by the group's agent (`kind: "agent"`). */
data class AgentRow(override val key: String, val msg: Message, val firstOfRun: Boolean) : ChatRow
data class PendingRow(override val key: String, val p: PendingSend) : ChatRow

private const val RUN_GAP_MS = 5 * 60_000L

/** Oldest-first messages → rows, newest first (for a reverse-layout list). */
fun buildRows(messages: List<Message>, pending: List<PendingSend>, meId: String?): List<ChatRow> {
    val out = ArrayList<ChatRow>(messages.size + pending.size + 8)
    var lastDay: java.time.LocalDate? = null
    for ((i, m) in messages.withIndex()) {
        val day = Time.localDate(m.createdAt)
        if (day != lastDay) {
            out += DayRow("day-${day}", Time.dayLabel(m.createdAt))
            lastDay = day
        }
        when {
            m.kind == "event" -> out += EventRow(m.id, m)
            m.kind == "ai" -> out += AiRow(m.id, m)
            m.isAgent -> {
                val prev = messages.getOrNull(i - 1)
                val joined = prev != null && prev.isAgent && Time.localDate(prev.createdAt) == day &&
                    kotlin.math.abs(m.createdAt - prev.createdAt) < RUN_GAP_MS
                out += AgentRow(m.id, m, firstOfRun = !joined)
            }
            else -> {
                val prev = messages.getOrNull(i - 1)
                val next = messages.getOrNull(i + 1)
                fun sameRun(a: Message?, b: Message?) = a != null && b != null &&
                    (a.kind == "text" || a.kind == "media") && (b.kind == "text" || b.kind == "media") &&
                    a.userId == b.userId && Time.localDate(a.createdAt) == Time.localDate(b.createdAt) &&
                    kotlin.math.abs(b.createdAt - a.createdAt) < RUN_GAP_MS
                out += BubbleRow(m.id, m, mine = m.userId != null && m.userId == meId,
                    firstOfRun = !sameRun(prev, m), lastOfRun = !sameRun(m, next))
            }
        }
    }
    if (pending.isNotEmpty()) {
        val today = java.time.LocalDate.now()
        if (lastDay != today) out += DayRow("day-$today", "Today")
        pending.forEach { out += PendingRow(it.key, it) }
    }
    out.reverse()
    return out
}

/**
 * The chat transcript: reverse layout (newest at the bottom), pages older history when
 * scrolled to the top, typing line at the bottom.
 */
@Composable
fun MessageList(
    rows: List<ChatRow>,
    members: List<Member>,
    typingNames: List<String>,
    hasMore: Boolean,
    loadingOlder: Boolean,
    onLoadOlder: () -> Unit,
    onOpenMedia: (Media) -> Unit,
    onEventTap: ((Message) -> Unit)?,
    onRetry: (String) -> Unit,
    onDiscard: (String) -> Unit,
    modifier: Modifier = Modifier,
    startLabel: String = "This is the start of the chat",
    listState: LazyListState = rememberLazyListState(),
    contentPadding: PaddingValues = PaddingValues(vertical = 8.dp),
    meId: String? = null,
    agent: AgentInfo? = null,
    busyLine: String? = null,
    pressing: Set<String> = emptySet(),
    nameOf: (String?) -> String? = { null },
    onReact: ((messageId: String, emoji: String) -> Unit)? = null,
    onPress: ((messageId: String, buttonId: String) -> Unit)? = null,
) {
    val memberById = remember(members) { members.associateBy { it.id } }
    var expanded by rememberSaveable { mutableStateOf<String?>(null) }
    // Message whose card image is open full screen (looked up live, so a computer card keeps updating).
    var viewing by rememberSaveable { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val api = LocalContainer.current.api
    val toggle: (String) -> Unit = { key -> expanded = if (expanded == key) null else key }
    val reactions: @Composable (Message, Boolean) -> Unit = { m, mine ->
        ReactionsUnder(
            m, mine, meId, expanded == m.id,
            onReact = onReact?.let { r -> { e: String -> expanded = null; r(m.id, e) } },
            startPad = if (mine) 0.dp else 44.dp,
        )
    }

    // Page older messages when the top (= end of the reversed list) comes into view.
    val nearTop by remember(rows.size) {
        derivedStateOf {
            val last = listState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0
            rows.isNotEmpty() && last >= rows.size - 4
        }
    }
    LaunchedEffect(nearTop, hasMore, rows.size) {
        if (nearTop && hasMore && !loadingOlder) onLoadOlder()
    }

    Box(modifier) {
        LazyColumn(
            state = listState,
            reverseLayout = true,
            modifier = Modifier.fillMaxSize(),
            contentPadding = contentPadding,
        ) {
            if (busyLine != null) {
                item(key = "agent-busy") { AgentBusyLine(busyLine) }
            }
            if (typingNames.isNotEmpty()) {
                item(key = "typing") { TypingLine(typingNames) }
            }
            items(rows, key = { it.key }, contentType = { it::class }) { row ->
                when (row) {
                    is DayRow -> DaySeparator(row.label)
                    is EventRow -> EventCapsule(row.msg, onEventTap)
                    is AiRow -> Column {
                        SharedAiRow(row.msg, memberById, agent?.name?.ifBlank { null } ?: "Shout", onLongPress = { toggle(row.key) })
                        reactions(row.msg, false)
                    }
                    is AgentRow -> Column {
                        AgentMessage(
                            row, agent,
                            showTime = expanded == row.key,
                            onLongPress = { toggle(row.key) },
                            nameOf = nameOf,
                            imageUrl = row.msg.card?.image?.takeIf { it.isNotBlank() }?.let { api.resolveImage(it) },
                            onOpenImage = { viewing = row.msg.id },
                            pressing = pressing,
                            onPress = onPress,
                        )
                        reactions(row.msg, false)
                    }
                    is BubbleRow -> Column {
                        MessageBubble(
                            row, memberById[row.msg.userId],
                            showTime = expanded == row.key,
                            onLongPress = { toggle(row.key) },
                            onOpenMedia = onOpenMedia,
                        )
                        // Cards and buttons can ride on any message (AGENT.md); rare outside agent rows.
                        if (row.msg.card != null || row.msg.buttons.isNotEmpty()) {
                            CardBubble(
                                row.msg, nameOf,
                                imageUrl = row.msg.card?.image?.takeIf { it.isNotBlank() }?.let { api.resolveImage(it) },
                                onOpenImage = { viewing = row.msg.id },
                                pressing = pressing, onPress = onPress,
                                modifier = Modifier
                                    .align(if (row.mine) Alignment.End else Alignment.Start)
                                    .padding(start = if (row.mine) 48.dp else 56.dp, end = if (row.mine) 12.dp else 48.dp, top = 4.dp),
                            )
                        }
                        reactions(row.msg, row.mine)
                    }
                    is PendingRow -> PendingBubble(row.p, onRetry, onDiscard)
                }
            }
            item(key = "top") {
                Box(Modifier.fillMaxWidth().padding(vertical = 16.dp), contentAlignment = Alignment.Center) {
                    when {
                        loadingOlder -> CircularProgressIndicator(Modifier.size(22.dp), color = Tokens.accent, strokeWidth = 2.dp)
                        !hasMore -> Text(startLabel, style = MaterialTheme.typography.bodySmall, textAlign = TextAlign.Center)
                        else -> Spacer(Modifier.height(22.dp))
                    }
                }
            }
        }

        viewing?.let { id ->
            val m = rows.firstNotNullOfOrNull { r ->
                when (r) {
                    is AgentRow -> r.msg.takeIf { it.id == id }
                    is BubbleRow -> r.msg.takeIf { it.id == id }
                    else -> null
                }
            }
            val url = m?.card?.image?.takeIf { it.isNotBlank() }?.let { api.resolveImage(it) }
            if (url != null) ImageViewerDialog(url, title = m.card?.title, onDismiss = { viewing = null })
            else LaunchedEffect(id) { viewing = null } // the message (or its image) went away
        }

        val showJump by remember { derivedStateOf { listState.firstVisibleItemIndex > 4 } }
        AnimatedVisibility(
            showJump, enter = fadeIn(), exit = fadeOut(),
            modifier = Modifier.align(Alignment.BottomEnd).padding(12.dp),
        ) {
            SmallFloatingActionButton(
                onClick = { scope.launch { listState.animateScrollToItem(0) } },
                containerColor = Tokens.surface, contentColor = Tokens.text, shape = CircleShape,
            ) { Icon(Icons.Filled.KeyboardArrowDown, contentDescription = "Latest") }
        }
    }
}

@Composable
private fun DaySeparator(label: String) {
    Box(Modifier.fillMaxWidth().padding(vertical = 12.dp), contentAlignment = Alignment.Center) {
        Text(label, style = MaterialTheme.typography.labelMedium, color = Tokens.muted)
    }
}

@Composable
private fun TypingLine(names: List<String>) {
    val text = when (names.size) {
        1 -> "${names[0]} is typing…"
        2 -> "${names[0]} and ${names[1]} are typing…"
        else -> "Several people are typing…"
    }
    Text(text, style = MaterialTheme.typography.bodySmall, color = Tokens.muted,
        modifier = Modifier.padding(horizontal = 20.dp, vertical = 6.dp))
}

@Composable
private fun EventCapsule(m: Message, onTap: ((Message) -> Unit)?) {
    Box(Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 6.dp), contentAlignment = Alignment.Center) {
        Text(
            m.text,
            style = MaterialTheme.typography.bodySmall,
            color = Tokens.muted,
            textAlign = TextAlign.Center,
            modifier = Modifier
                .clip(Radius.capsule)
                .background(Tokens.surface2)
                .then(if (onTap != null) Modifier.clickable { onTap(m) } else Modifier)
                .padding(horizontal = 14.dp, vertical = 6.dp),
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SharedAiRow(m: Message, members: Map<String, Member>, agentName: String, onLongPress: () -> Unit) {
    val by = m.sharedBy?.let { members[it]?.name ?: it } ?: "someone"
    val shape = Radius.bubble
    val view = LocalView.current
    Column(Modifier.fillMaxWidth().padding(start = 56.dp, end = 48.dp, top = 6.dp, bottom = 6.dp)) {
        Box(
            Modifier
                .clip(shape)
                .background(Brush.linearGradient(listOf(Tokens.accent, Tokens.amber)))
                .padding(1.dp)
                .clip(shape)
                .background(Tokens.surface)
                .combinedClickable(onClick = {}, onLongClick = { Haptics.light(view); onLongPress() })
                .padding(horizontal = 14.dp, vertical = 10.dp),
        ) {
            Column {
                Text("✦ $agentName", style = MaterialTheme.typography.labelMedium, color = Tokens.accent, fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(4.dp))
                Text(m.text, style = MaterialTheme.typography.bodyMedium, color = Tokens.text)
            }
        }
        Text("shared by $by", style = MaterialTheme.typography.labelSmall, color = Tokens.muted,
            modifier = Modifier.padding(start = 14.dp, top = 4.dp))
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun MessageBubble(
    row: BubbleRow,
    member: Member?,
    showTime: Boolean,
    onLongPress: () -> Unit,
    onOpenMedia: (Media) -> Unit,
) {
    val m = row.msg
    val view = LocalView.current
    val top = if (row.firstOfRun) 8.dp else 2.dp
    Column(
        Modifier.fillMaxWidth().padding(start = 12.dp, end = 12.dp, top = top),
        horizontalAlignment = if (row.mine) Alignment.End else Alignment.Start,
    ) {
        if (!row.mine && row.firstOfRun) {
            Text(
                member?.name ?: "Someone",
                style = MaterialTheme.typography.labelMedium,
                color = parseHexColor(member?.color, Tokens.muted),
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier.padding(start = 48.dp, bottom = 2.dp),
            )
        }
        Row(verticalAlignment = Alignment.Top) {
            if (!row.mine) {
                if (row.firstOfRun) Avatar(member?.name ?: "?", member?.color, member?.avatarUrl, 36.dp)
                else Spacer(Modifier.width(36.dp))
                Spacer(Modifier.width(8.dp))
            }
            BoxWithConstraints(Modifier.weight(1f, fill = false)) {
                val maxW = maxWidth * 0.82f
                Column(horizontalAlignment = if (row.mine) Alignment.End else Alignment.Start) {
                    val longPress = Modifier.combinedClickable(
                        onClick = { m.media?.let(onOpenMedia) },
                        onLongClick = { Haptics.light(view); onLongPress() },
                    )
                    m.media?.let { media ->
                        MediaThumb(media, Modifier.widthIn(max = minOf(maxW, 260.dp)).then(longPress))
                    }
                    if (m.text.isNotBlank()) {
                        if (m.media != null) Spacer(Modifier.height(4.dp))
                        Text(
                            m.text,
                            style = MaterialTheme.typography.bodyLarge,
                            color = if (row.mine) Tokens.accentText else Tokens.text,
                            modifier = Modifier
                                .widthIn(max = maxW)
                                .clip(Radius.bubble)
                                .background(if (row.mine) Tokens.accent else Tokens.surface)
                                .then(if (row.mine) Modifier else Modifier.border(1.dp, Tokens.border, Radius.bubble))
                                .combinedClickable(onClick = {}, onLongClick = { Haptics.light(view); onLongPress() })
                                .padding(horizontal = 14.dp, vertical = 9.dp),
                        )
                    }
                }
            }
        }
        if (showTime) {
            Text(
                Time.full(m.createdAt),
                style = MaterialTheme.typography.labelSmall, color = Tokens.muted,
                modifier = Modifier.padding(start = if (row.mine) 0.dp else 48.dp, top = 2.dp, end = 4.dp),
            )
        }
    }
}

/**
 * A row from the group's agent: ✦ avatar on the gradient, its name in accent, and a surface bubble
 * with a 1 dp gradient border holding the text, any card, and the card's buttons.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun AgentMessage(
    row: AgentRow,
    agent: AgentInfo?,
    showTime: Boolean,
    onLongPress: () -> Unit,
    nameOf: (String?) -> String?,
    imageUrl: String?,
    onOpenImage: () -> Unit,
    pressing: Set<String>,
    onPress: ((String, String) -> Unit)?,
) {
    val m = row.msg
    val view = LocalView.current
    Column(Modifier.fillMaxWidth().padding(start = 12.dp, end = 12.dp, top = if (row.firstOfRun) 8.dp else 2.dp)) {
        if (row.firstOfRun) {
            Text(
                agent?.name?.ifBlank { null } ?: "Shout",
                style = MaterialTheme.typography.labelMedium, color = Tokens.accent, fontWeight = FontWeight.SemiBold,
                modifier = Modifier.padding(start = 48.dp, bottom = 2.dp),
            )
        }
        Row(verticalAlignment = Alignment.Top) {
            if (row.firstOfRun) AgentAvatar(36.dp, agent?.emoji) else Spacer(Modifier.width(36.dp))
            Spacer(Modifier.width(8.dp))
            BoxWithConstraints(Modifier.weight(1f, fill = false)) {
                val maxW = maxWidth * 0.88f
                val hasCard = m.card != null || m.buttons.isNotEmpty()
                GradientBorderBox(
                    Modifier
                        .widthIn(max = maxW)
                        .then(if (m.card != null) Modifier.width(maxW) else Modifier),
                ) {
                    Column(
                        Modifier
                            .combinedClickable(onClick = {}, onLongClick = { Haptics.light(view); onLongPress() })
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        if (m.text.isNotBlank() || !hasCard) {
                            Text(m.text, style = MaterialTheme.typography.bodyLarge, color = Tokens.text)
                        }
                        m.card?.let { card ->
                            val inner = m.text.isNotBlank()
                            MessageCard(
                                card, m.id, nameOf,
                                onOpenImage = onOpenImage, imageUrl = imageUrl,
                                modifier = if (inner) Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(Tokens.surface2)
                                    .padding(12.dp) else Modifier.fillMaxWidth(),
                            )
                        }
                        if (m.buttons.isNotEmpty()) {
                            CardButtons(
                                m.buttons, active = m.buttonsActive && onPress != null,
                                pressing = { b -> "${m.id}/${b.id}" in pressing },
                                onPress = { b -> onPress?.invoke(m.id, b.id) },
                            )
                        }
                    }
                }
            }
        }
        if (showTime) {
            Text(
                Time.full(m.createdAt),
                style = MaterialTheme.typography.labelSmall, color = Tokens.muted,
                modifier = Modifier.padding(start = 48.dp, top = 2.dp),
            )
        }
    }
}

/** A card (and its buttons) carried by a non-agent message, drawn as a small card under the bubble. */
@Composable
private fun CardBubble(
    m: Message,
    nameOf: (String?) -> String?,
    imageUrl: String?,
    onOpenImage: () -> Unit,
    pressing: Set<String>,
    onPress: ((String, String) -> Unit)?,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier
            .widthIn(max = 320.dp)
            .clip(Radius.card)
            .background(Tokens.surface)
            .border(1.dp, Tokens.border, Radius.card)
            .padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        m.card?.let { MessageCard(it, m.id, nameOf, onOpenImage = onOpenImage, imageUrl = imageUrl) }
        if (m.buttons.isNotEmpty()) {
            CardButtons(
                m.buttons, active = m.buttonsActive && onPress != null,
                pressing = { b -> "${m.id}/${b.id}" in pressing },
                onPress = { b -> onPress?.invoke(m.id, b.id) },
            )
        }
    }
}

/** Reaction pills under a bubble, plus the long-press picker when this message is selected. */
@Composable
private fun ReactionsUnder(
    m: Message,
    mine: Boolean,
    meId: String?,
    picking: Boolean,
    onReact: ((String) -> Unit)?,
    startPad: androidx.compose.ui.unit.Dp,
) {
    val hasPills = m.reactions.values.any { it.isNotEmpty() }
    if (!hasPills && !(picking && onReact != null)) return
    Column(
        Modifier.fillMaxWidth().padding(start = 12.dp + startPad, end = 12.dp, top = 4.dp),
        horizontalAlignment = if (mine) Alignment.End else Alignment.Start,
    ) {
        if (hasPills) ReactionPills(m.reactions, meId, onReact)
        if (picking && onReact != null) {
            val chosen = m.reactions.filterValues { meId != null && meId in it }.keys
            ReactionPicker(chosen, onPick = onReact)
        }
    }
}

/** Rounded image thumbnail, or a video poster frame with a play glyph. */
@Composable
fun MediaThumb(media: Media, modifier: Modifier = Modifier) {
    val ratio = if ((media.width ?: 0) > 0 && (media.height ?: 0) > 0) {
        (media.width!!.toFloat() / media.height!!).coerceIn(0.5f, 2f)
    } else 4f / 3f
    val shape = RoundedCornerShape(18.dp)
    Box(
        modifier
            .clip(shape)
            .background(Tokens.surface2)
            .aspectRatio(ratio),
        contentAlignment = Alignment.Center,
    ) {
        if (media.isVideo) {
            VideoPoster(media.url, Modifier.fillMaxSize())
            Box(
                Modifier.size(52.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f)),
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.Filled.PlayArrow, contentDescription = "Play video", tint = Color.White, modifier = Modifier.size(32.dp)) }
            media.durationMs?.let { d ->
                Text(
                    "%d:%02d".format(d / 60000, (d / 1000) % 60),
                    color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.align(Alignment.BottomEnd).padding(8.dp)
                        .clip(Radius.capsule).background(Color.Black.copy(alpha = 0.5f)).padding(horizontal = 6.dp, vertical = 2.dp),
                )
            }
        } else {
            AsyncImage(model = media.url, contentDescription = "Photo", contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        }
    }
}

@Composable
private fun VideoPoster(url: String, modifier: Modifier) {
    val c = LocalContainer.current
    val bmp by produceState(VideoThumbs.cached(url), url) {
        if (value == null) {
            val headers = if (c.api.isOurs(url)) c.session.token?.let { mapOf("Authorization" to "Bearer $it") } ?: emptyMap() else emptyMap()
            value = VideoThumbs.load(url, headers)
        }
    }
    bmp?.let { Image(it.asImageBitmap(), contentDescription = null, contentScale = ContentScale.Crop, modifier = modifier) }
}

@Composable
private fun PendingBubble(p: PendingSend, onRetry: (String) -> Unit, onDiscard: (String) -> Unit) {
    Column(Modifier.fillMaxWidth().padding(start = 12.dp, end = 12.dp, top = 4.dp), horizontalAlignment = Alignment.End) {
        val alpha = if (p.failed != null) 0.55f else 0.75f
        if (p.localUri != null || p.media != null) {
            Box(Modifier.widthIn(max = 220.dp), contentAlignment = Alignment.Center) {
                if (p.media != null) MediaThumb(p.media, Modifier.fillMaxWidth())
                else LocalThumb(p.localUri!!, p.isVideo)
                p.progress?.let {
                    Box(Modifier.size(56.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.4f)), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(progress = { it }, color = Color.White, strokeWidth = 3.dp, modifier = Modifier.size(40.dp))
                    }
                }
            }
        }
        if (p.text.isNotBlank()) {
            Text(
                p.text,
                style = MaterialTheme.typography.bodyLarge,
                color = Tokens.accentText,
                modifier = Modifier
                    .widthIn(max = 300.dp)
                    .clip(Radius.bubble)
                    .background(Tokens.accent.copy(alpha = alpha))
                    .padding(horizontal = 14.dp, vertical = 9.dp),
            )
        }
        when {
            p.failed != null -> Row(Modifier.padding(top = 2.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("Not sent: ${p.failed}", style = MaterialTheme.typography.labelSmall, color = Tokens.bad, modifier = Modifier.widthIn(max = 220.dp))
                Text("Retry", style = MaterialTheme.typography.labelSmall, color = Tokens.accent, fontWeight = FontWeight.Bold,
                    modifier = Modifier.clickable { onRetry(p.key) })
                Text("Delete", style = MaterialTheme.typography.labelSmall, color = Tokens.muted,
                    modifier = Modifier.clickable { onDiscard(p.key) })
            }
            p.progress != null -> Text("Uploading ${(p.progress * 100).toInt()}%", style = MaterialTheme.typography.labelSmall, color = Tokens.muted)
            else -> Text("Sending…", style = MaterialTheme.typography.labelSmall, color = Tokens.muted)
        }
    }
}

@Composable
private fun LocalThumb(uri: Uri, isVideo: Boolean) {
    Box(Modifier.fillMaxWidth().aspectRatio(4f / 3f).clip(RoundedCornerShape(18.dp)).background(Tokens.surface2), contentAlignment = Alignment.Center) {
        if (isVideo) Text("🎥", fontSize = 36.sp)
        else AsyncImage(model = uri, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
    }
}
