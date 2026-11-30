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
import com.example.shout.data.Media
import com.example.shout.data.Member
import com.example.shout.data.Message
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
        when (m.kind) {
            "event" -> out += EventRow(m.id, m)
            "ai" -> out += AiRow(m.id, m)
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
) {
    val memberById = remember(members) { members.associateBy { it.id } }
    var expanded by rememberSaveable { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()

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
            if (typingNames.isNotEmpty()) {
                item(key = "typing") { TypingLine(typingNames) }
            }
            items(rows, key = { it.key }, contentType = { it::class }) { row ->
                when (row) {
                    is DayRow -> DaySeparator(row.label)
                    is EventRow -> EventCapsule(row.msg, onEventTap)
                    is AiRow -> SharedAiRow(row.msg, memberById)
                    is BubbleRow -> MessageBubble(
                        row, memberById[row.msg.userId],
                        showTime = expanded == row.key,
                        onLongPress = { expanded = if (expanded == row.key) null else row.key },
                        onOpenMedia = onOpenMedia,
                    )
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

@Composable
private fun SharedAiRow(m: Message, members: Map<String, Member>) {
    val by = m.sharedBy?.let { members[it]?.name ?: it } ?: "someone"
    val shape = Radius.bubble
    Column(Modifier.fillMaxWidth().padding(start = 56.dp, end = 48.dp, top = 6.dp, bottom = 6.dp)) {
        Box(
            Modifier
                .clip(shape)
                .background(Brush.linearGradient(listOf(Tokens.accent, Tokens.amber)))
                .padding(1.dp)
                .clip(shape)
                .background(Tokens.surface)
                .padding(horizontal = 14.dp, vertical = 10.dp),
        ) {
            Column {
                Text("✦ Shout", style = MaterialTheme.typography.labelMedium, color = Tokens.accent, fontWeight = FontWeight.Bold)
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
