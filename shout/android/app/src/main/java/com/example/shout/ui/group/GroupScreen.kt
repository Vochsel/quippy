package com.example.shout.ui.group

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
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
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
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
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.example.shout.AppContainer
import com.example.shout.data.ConnStatus
import com.example.shout.data.GroupConnection
import com.example.shout.data.GroupLive
import com.example.shout.data.Space
import com.example.shout.ui.LocalContainer
import com.example.shout.ui.builder.BuilderSheet
import com.example.shout.ui.chat.ChatEffects
import com.example.shout.ui.chat.ChatViewModel
import com.example.shout.ui.chat.FullChat
import com.example.shout.ui.chat.previewText
import com.example.shout.ui.chat.spaceForEvent
import com.example.shout.ui.components.Dot
import com.example.shout.ui.components.ErrorBanner
import com.example.shout.ui.theme.Tokens
import kotlinx.coroutines.launch

/** Holds the group's live connection for screens that aren't a single space. */
class GroupViewModel(private val c: AppContainer, val gid: String) : ViewModel() {
    val conn: GroupConnection = c.hub.acquire(gid)
    val live = conn.live
    override fun onCleared() = c.hub.release(conn)
}

@Composable
fun connectionLabel(live: GroupLive): String? = when {
    !live.loaded && live.error != null -> null
    live.status == ConnStatus.Connected -> null
    live.status == ConnStatus.Connecting -> "Connecting…"
    live.status == ConnStatus.Reconnecting -> "Reconnecting…"
    else -> null
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GroupScreen(
    gid: String,
    onBack: () -> Unit,
    onInfo: () -> Unit,
    onOpenSpace: (String) -> Unit,
    onOpenMedia: (String, String) -> Unit,
) {
    val c = LocalContainer.current
    val gvm: GroupViewModel = viewModel(key = "group-$gid") { GroupViewModel(c, gid) }
    val live by gvm.live.collectAsStateWithLifecycle()
    var showBuilder by remember { mutableStateOf(false) }

    Scaffold(
        containerColor = Tokens.bg,
        topBar = {
            CenterAlignedTopAppBar(
                colors = TopAppBarDefaults.centerAlignedTopAppBarColors(containerColor = Tokens.bg),
                navigationIcon = {
                    IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back", tint = Tokens.text) }
                },
                title = {
                    Column(
                        Modifier.clip(RoundedCornerShape(12.dp)).clickable(onClick = onInfo).padding(horizontal = 8.dp, vertical = 2.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        val g = live.group
                        Text(
                            if (g != null) "${g.emoji} ${g.name}" else "…",
                            style = MaterialTheme.typography.titleMedium, color = Tokens.text, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        )
                        val sub = connectionLabel(live) ?: if (live.loaded) "${live.online.size} online · ${live.members.size} members" else null
                        sub?.let { Text(it, style = MaterialTheme.typography.labelSmall, color = Tokens.muted) }
                    }
                },
                actions = {
                    IconButton(onClick = { showBuilder = true }) { Icon(Icons.Filled.Add, contentDescription = "New space", tint = Tokens.text) }
                },
            )
        },
    ) { pad ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(top = pad.calculateTopPadding())
                .navigationBarsPadding()
                .imePadding(),
        ) {
            if (!live.loaded) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    if (live.error != null) ErrorBanner(live.error!!, Modifier.padding(24.dp))
                    else CircularProgressIndicator(color = Tokens.accent)
                }
                return@Column
            }
            Rail(live, onOpenSpace = onOpenSpace, onNew = { showBuilder = true })
            HorizontalDivider(color = Tokens.border)
            val lounge = live.lounge
            if (lounge == null) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text("This group has no lounge yet.", color = Tokens.muted)
                }
            } else {
                val vm: ChatViewModel = viewModel(key = "chat-$gid-${lounge.id}") { ChatViewModel(c, gid, lounge.id) }
                ChatEffects(vm, live)
                FullChat(
                    vm, live,
                    onOpenMedia = { m -> onOpenMedia(m.url, if (m.isVideo) "video" else "image") },
                    onEventTap = { m -> spaceForEvent(live, m)?.let { onOpenSpace(it.id) } },
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }

    if (showBuilder) {
        BuilderSheet(
            gid = gid,
            groupName = live.group?.name ?: "the group",
            changeSpace = null,
            onDismiss = { showBuilder = false },
            onOpenSpace = { sid -> showBuilder = false; onOpenSpace(sid) },
        )
    }
}

/** Live tiles for the group's spaces, 148×84, radius 18; last tile is "＋ New space". */
@Composable
private fun Rail(live: GroupLive, onOpenSpace: (String) -> Unit, onNew: () -> Unit) {
    LazyRow(
        Modifier.fillMaxWidth().padding(vertical = 10.dp),
        contentPadding = PaddingValues(horizontal = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        items(live.rail, key = { it.id }) { sp -> RailTile(sp, live, onClick = { onOpenSpace(sp.id) }) }
        item(key = "new") { NewSpaceTile(onNew) }
    }
}

fun tileSummary(sp: Space, live: GroupLive): String {
    live.states[sp.id]?.summary?.takeIf { it.isNotBlank() }?.let { return it }
    val last = live.messages[sp.id]?.lastOrNull { it.kind != "event" } ?: live.messages[sp.id]?.lastOrNull()
    if (last != null) {
        val who = if (last.isAgent) "✦ ${live.agent?.name ?: "Shout"}" else live.member(last.userId)?.name
        val body = last.previewText().ifBlank { if (last.media != null) "📎 Media" else "" }
        return if (who != null && last.kind != "event") "$who: $body" else body
    }
    return sp.app?.description?.takeIf { it.isNotBlank() } ?: "Nothing here yet"
}

fun isUnread(sp: Space, live: GroupLive): Boolean {
    val last = live.messages[sp.id]?.lastOrNull() ?: return false
    if (last.userId != null && last.userId == live.me?.id) return false
    return last.seq > (live.reads[sp.id] ?: 0)
}

@Composable
private fun RailTile(sp: Space, live: GroupLive, onClick: () -> Unit) {
    val summary = tileSummary(sp, live)
    val unread = isUnread(sp, live)
    val scale = remember { Animatable(1f) }
    val glow = remember { Animatable(0f) }
    var prev by remember { mutableStateOf(summary) }
    LaunchedEffect(summary) {
        if (summary != prev) {
            prev = summary
            launch {
                scale.animateTo(1.04f, tween(140))
                scale.animateTo(1f, spring(dampingRatio = Spring.DampingRatioMediumBouncy))
            }
            glow.snapTo(1f)
            glow.animateTo(0f, tween(1100))
        }
    }
    val shape = RoundedCornerShape(18.dp)
    Box(
        Modifier
            .scale(scale.value)
            .size(width = 148.dp, height = 84.dp)
            .clip(shape)
            .background(Tokens.surface)
            .border(if (glow.value > 0.01f) 2.dp else 1.dp, if (glow.value > 0.01f) Tokens.accent.copy(alpha = glow.value) else Tokens.border, shape)
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 8.dp),
    ) {
        Column {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(sp.emoji, fontSize = 22.sp)
                Spacer(Modifier.width(6.dp))
                Text(sp.name, style = MaterialTheme.typography.titleSmall, color = Tokens.text, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f))
            }
            Spacer(Modifier.height(2.dp))
            Text(summary, style = MaterialTheme.typography.bodySmall.copy(fontSize = 12.sp, lineHeight = 15.sp), maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        if (unread) Dot(Tokens.accent, 9.dp, Modifier.align(Alignment.TopEnd))
    }
}

@Composable
private fun NewSpaceTile(onClick: () -> Unit) {
    val border = Tokens.muted.copy(alpha = 0.6f)
    Box(
        Modifier
            .size(width = 148.dp, height = 84.dp)
            .clip(RoundedCornerShape(18.dp))
            .drawBehind {
                drawRoundRect(
                    color = border,
                    style = Stroke(width = 1.5.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(10f, 8f))),
                    cornerRadius = CornerRadius(18.dp.toPx()),
                )
            }
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Text("＋ New space", style = MaterialTheme.typography.titleSmall, color = Tokens.muted)
    }
}
