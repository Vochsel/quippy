package com.example.shout.ui.today

import android.Manifest
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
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
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import com.example.shout.AppContainer
import com.example.shout.data.Attention
import com.example.shout.data.GroupSummary
import com.example.shout.data.QuickAction
import com.example.shout.push.Push
import com.example.shout.ui.LocalContainer
import com.example.shout.ui.components.Avatar
import com.example.shout.ui.components.EmojiCircle
import com.example.shout.ui.components.EmptyLine
import com.example.shout.ui.components.ErrorBanner
import com.example.shout.ui.components.Face
import com.example.shout.ui.components.FacePile
import com.example.shout.ui.components.LocalToaster
import com.example.shout.ui.components.PrimaryButton
import com.example.shout.ui.components.SectionTitle
import com.example.shout.ui.components.ShoutCard
import com.example.shout.ui.theme.Radius
import com.example.shout.ui.theme.Tokens
import com.example.shout.util.Haptics
import com.example.shout.util.Time
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

data class TodayUi(
    val loading: Boolean = true,
    val refreshing: Boolean = false,
    val attention: List<Attention> = emptyList(),
    val groups: List<GroupSummary> = emptyList(),
    val error: String? = null,
    val unauthorized: Boolean = false,
    /** "<spaceId>/<action name>" currently running. */
    val acting: String? = null,
)

class TodayViewModel(private val c: AppContainer) : ViewModel() {
    val ui = MutableStateFlow(TodayUi())

    init {
        viewModelScope.launch { c.refreshSignal.collect { refresh(quiet = true) } }
    }

    fun refresh(quiet: Boolean = false) {
        if (!quiet) ui.update { it.copy(refreshing = it.groups.isNotEmpty() || it.attention.isNotEmpty()) }
        viewModelScope.launch {
            runCatching { c.api.home() }
                .onSuccess { h ->
                    ui.update { it.copy(loading = false, refreshing = false, attention = h.attention, groups = h.groups, error = null, unauthorized = false) }
                }
                .onFailure { e ->
                    val code = (e as? com.example.shout.data.ShoutException)?.code ?: 0
                    ui.update { it.copy(loading = false, refreshing = false, error = e.message, unauthorized = code == 401) }
                }
        }
    }

    fun act(a: Attention, qa: QuickAction, onResult: (Boolean, String?) -> Unit) {
        ui.update { it.copy(acting = "${a.spaceId}/${qa.name}") }
        viewModelScope.launch {
            val conn = c.hub.peek(a.groupId)
            val r = runCatching {
                if (conn != null && conn.connected) conn.act(a.spaceId, qa.name, qa.params)
                else c.api.act(a.groupId, a.spaceId, qa.name, qa.params)
            }
            ui.update { it.copy(acting = null) }
            onResult(r.isSuccess, r.exceptionOrNull()?.message)
            refresh(quiet = true)
        }
    }

    fun signOut() = viewModelScope.launch { c.session.signOut() }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TodayScreen(
    onOpenGroup: (String) -> Unit,
    onOpenSpace: (String, String) -> Unit,
    onProfile: () -> Unit,
    onNewGroup: () -> Unit,
) {
    val c = LocalContainer.current
    val vm: TodayViewModel = viewModel { TodayViewModel(c) }
    val ui by vm.ui.collectAsStateWithLifecycle()
    val session by c.session.session.collectAsStateWithLifecycle()
    val me = session?.user

    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { vm.refresh(quiet = true) }

    // Ask for notification permission once (Android 13+), then register for push.
    val ctx = LocalContext.current
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { }
    LaunchedEffect(session?.signedIn) {
        val s = session ?: return@LaunchedEffect
        if (!s.signedIn || !s.notifications) return@LaunchedEffect
        if (Build.VERSION.SDK_INT >= 33 && !s.askedNotificationPermission) {
            c.session.setAskedNotificationPermission()
            permission.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
        Push.register(ctx.applicationContext) { token ->
            c.scope.launch { runCatching { c.api.registerDevice(token) } }
        }
    }

    Box(Modifier.fillMaxSize().background(Tokens.bg)) {
        PullToRefreshBox(
            isRefreshing = ui.refreshing,
            onRefresh = { vm.refresh() },
            modifier = Modifier.fillMaxSize().statusBarsPadding(),
        ) {
            LazyColumn(
                Modifier.fillMaxSize(),
                contentPadding = PaddingValues(bottom = 32.dp),
            ) {
                item {
                    Row(
                        Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, top = 12.dp, bottom = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("Today", style = MaterialTheme.typography.headlineLarge, color = Tokens.text, modifier = Modifier.weight(1f))
                        IconButton(onClick = onNewGroup) {
                            Icon(Icons.Filled.Add, contentDescription = "New or join group", tint = Tokens.text)
                        }
                        IconButton(onClick = onProfile) {
                            Avatar(me?.name ?: "?", me?.color, me?.avatarUrl, 34.dp)
                        }
                    }
                }
                if (ui.error != null) item {
                    ErrorBanner(
                        ui.error!!,
                        Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                        action = if (ui.unauthorized) "Sign out" else "Retry",
                        onAction = { if (ui.unauthorized) vm.signOut() else vm.refresh() },
                    )
                }
                item { SectionTitle("Up to you", Modifier.padding(top = 8.dp)) }
                item {
                    if (ui.loading) {
                        Box(Modifier.fillMaxWidth().height(150.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(color = Tokens.accent)
                        }
                    } else {
                        AttentionPager(ui, vm, onOpenSpace)
                    }
                }
                item { SectionTitle("Groups", Modifier.padding(top = 16.dp)) }
                if (!ui.loading && ui.groups.isEmpty()) item {
                    Column(Modifier.padding(horizontal = 16.dp)) {
                        EmptyLine("👋", "No groups yet. Start one or join your mates.")
                        PrimaryButton("Create or join a group", onClick = onNewGroup, modifier = Modifier.fillMaxWidth())
                    }
                }
                items(ui.groups, key = { it.id }) { g ->
                    GroupCard(g, onClick = { onOpenGroup(g.id) }, onSpace = { sid -> onOpenSpace(g.id, sid) })
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun AttentionPager(ui: TodayUi, vm: TodayViewModel, onOpenSpace: (String, String) -> Unit) {
    if (ui.attention.isEmpty()) {
        ShoutCard(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                EmojiCircle("🌤️", 48.dp, Tokens.good.copy(alpha = 0.12f))
                Spacer(Modifier.width(14.dp))
                Text("Nothing's on you. Nice.", style = MaterialTheme.typography.titleMedium, color = Tokens.text)
            }
        }
        return
    }
    val pager = rememberPagerState { ui.attention.size }
    Column {
        HorizontalPager(
            state = pager,
            contentPadding = PaddingValues(horizontal = 16.dp),
            pageSpacing = 12.dp,
        ) { i ->
            AttentionCard(ui.attention[i], ui, vm, onOpenSpace)
        }
        if (ui.attention.size > 1) {
            Row(Modifier.fillMaxWidth().padding(top = 10.dp), horizontalArrangement = Arrangement.Center) {
                repeat(ui.attention.size) { i ->
                    Box(
                        Modifier.padding(3.dp).size(if (i == pager.currentPage) 8.dp else 6.dp).clip(CircleShape)
                            .background(if (i == pager.currentPage) Tokens.accent else Tokens.border),
                    )
                }
            }
        }
    }
}

@Composable
private fun AttentionCard(a: Attention, ui: TodayUi, vm: TodayViewModel, onOpenSpace: (String, String) -> Unit) {
    val group = ui.groups.firstOrNull { it.id == a.groupId }
    val tile = group?.spaces?.firstOrNull { it.id == a.spaceId }
    val view = LocalView.current
    val toaster = LocalToaster.current

    ShoutCard(Modifier.fillMaxWidth(), onClick = { onOpenSpace(a.groupId, a.spaceId) }) {
        Column {
            Row(verticalAlignment = Alignment.Top) {
                EmojiCircle(tile?.emoji ?: a.spaceEmoji ?: group?.emoji ?: "📌", 48.dp)
                Spacer(Modifier.width(14.dp))
                Column(Modifier.weight(1f)) {
                    Text(a.text, style = MaterialTheme.typography.titleMedium, color = Tokens.text, maxLines = 3, overflow = TextOverflow.Ellipsis)
                    Spacer(Modifier.height(4.dp))
                    val caption = listOfNotNull(group?.name ?: a.groupName, tile?.name ?: a.spaceName).joinToString(" · ")
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (caption.isNotEmpty()) Text(caption, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                        a.due?.let {
                            Text("  ·  ", style = MaterialTheme.typography.bodySmall)
                            Text(Time.due(it), style = MaterialTheme.typography.bodySmall.copy(color = if (it < System.currentTimeMillis()) Tokens.bad else Tokens.accent))
                        }
                    }
                }
            }
            if (a.actions.isNotEmpty()) {
                Spacer(Modifier.height(14.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    a.actions.forEachIndexed { i, qa ->
                        val busy = ui.acting == "${a.spaceId}/${qa.name}"
                        val onClick = {
                            Haptics.light(view)
                            vm.act(a, qa) { ok, err ->
                                if (ok) { Haptics.success(view); toaster.show("✓ Done") }
                                else { Haptics.error(view); toaster.show(err ?: "That didn't work", error = true) }
                            }
                        }
                        val label = qa.label.ifBlank { qa.name }
                        if (i == 0) {
                            Button(
                                onClick = onClick, enabled = ui.acting == null, shape = Radius.capsule,
                                colors = ButtonDefaults.buttonColors(containerColor = Tokens.accent, contentColor = Tokens.accentText),
                            ) { if (busy) CircularProgressIndicator(Modifier.size(16.dp), color = Tokens.accentText, strokeWidth = 2.dp) else Text(label) }
                        } else {
                            OutlinedButton(
                                onClick = onClick, enabled = ui.acting == null, shape = Radius.capsule,
                                border = androidx.compose.foundation.BorderStroke(1.dp, Tokens.border),
                                colors = ButtonDefaults.outlinedButtonColors(contentColor = Tokens.text),
                            ) { if (busy) CircularProgressIndicator(Modifier.size(16.dp), color = Tokens.accent, strokeWidth = 2.dp) else Text(label) }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun GroupCard(g: GroupSummary, onClick: () -> Unit, onSpace: (String) -> Unit) {
    ShoutCard(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp), onClick = onClick, padding = PaddingValues(0.dp)) {
        Column(Modifier.padding(vertical = 16.dp)) {
            Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(g.emoji, style = MaterialTheme.typography.headlineMedium)
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text(g.name, style = MaterialTheme.typography.titleLarge, color = Tokens.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text("${g.memberCount} ${if (g.memberCount == 1) "member" else "members"}", style = MaterialTheme.typography.bodySmall)
                }
                FacePile(g.members.map { Face(it.id, it.name, it.color, it.avatarUrl) }, total = maxOf(g.memberCount, g.members.size))
                if (g.unread > 0) {
                    Spacer(Modifier.width(8.dp))
                    Text(
                        if (g.unread > 99) "99+" else g.unread.toString(),
                        color = Tokens.accentText, style = MaterialTheme.typography.labelMedium,
                        modifier = Modifier.clip(Radius.capsule).background(Tokens.accent).padding(horizontal = 8.dp, vertical = 2.dp),
                    )
                }
            }
            Spacer(Modifier.height(10.dp))
            val lm = g.lastMessage
            Text(
                if (lm == null) "No messages yet — say g'day" else listOfNotNull(lm.userName, lm.text.ifBlank { "📎 Media" }).joinToString(": "),
                style = MaterialTheme.typography.bodyMedium,
                color = if (lm == null) Tokens.muted else Tokens.text,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(horizontal = 16.dp),
            )
            val tiles = g.spaces.filter { it.kind != "lounge" }
            if (tiles.isNotEmpty()) {
                Spacer(Modifier.height(12.dp))
                LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(tiles, key = { it.id }) { t ->
                        com.example.shout.ui.components.Capsule(
                            text = t.summary.ifBlank { t.name }.ifBlank { "Space" },
                            leading = t.emoji,
                            onClick = { onSpace(t.id) },
                            modifier = Modifier.widthIn(max = 240.dp),
                        )
                    }
                }
            }
        }
    }
}
