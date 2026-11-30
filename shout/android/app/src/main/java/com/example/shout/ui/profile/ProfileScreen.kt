package com.example.shout.ui.profile

import android.Manifest
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.example.shout.BuildConfig
import com.example.shout.push.Notifications
import com.example.shout.push.Push
import com.example.shout.ui.LocalContainer
import com.example.shout.ui.components.Avatar
import com.example.shout.ui.components.LocalToaster
import com.example.shout.ui.components.PrimaryButton
import com.example.shout.ui.components.ServerDialog
import com.example.shout.ui.components.ShoutCard
import com.example.shout.ui.components.ShoutTextField
import com.example.shout.ui.theme.Tokens
import com.example.shout.util.parseHexColor
import kotlinx.coroutines.launch

/** Name, colour swatch, notifications, Server, Sign out. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ProfileScreen(onBack: () -> Unit) {
    val c = LocalContainer.current
    val ctx = LocalContext.current
    val session by c.session.session.collectAsStateWithLifecycle()
    val user = session?.user
    val scope = rememberCoroutineScope()
    val toaster = LocalToaster.current
    var name by remember(user?.name) { mutableStateOf(user?.name ?: "") }
    var saving by remember { mutableStateOf(false) }
    var showServer by remember { mutableStateOf(false) }
    var confirmSignOut by remember { mutableStateOf(false) }
    var permissionGranted by remember { mutableStateOf(Notifications.canPost(ctx)) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok ->
        permissionGranted = ok
        if (!ok) toaster.show("Notifications are blocked in Android settings", error = true)
    }

    // Refresh name/colour from the server.
    LaunchedEffect(Unit) {
        runCatching { c.api.me() }.onSuccess { c.session.setUser(it.user) }
    }

    Scaffold(
        containerColor = Tokens.bg,
        topBar = {
            TopAppBar(
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Tokens.bg),
                navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Tokens.text) } },
                title = { Text("Profile & settings", color = Tokens.text) },
            )
        },
    ) { pad ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(top = pad.calculateTopPadding())
                .verticalScroll(rememberScrollState())
                .navigationBarsPadding()
                .padding(16.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Avatar(user?.name ?: "?", user?.color, user?.avatarUrl, 72.dp)
                Spacer(Modifier.width(16.dp))
                Column {
                    Text(user?.name ?: "", style = MaterialTheme.typography.headlineMedium, color = Tokens.text)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        androidx.compose.foundation.layout.Box(
                            Modifier.size(14.dp).clip(CircleShape).background(parseHexColor(user?.color)),
                        )
                        Spacer(Modifier.width(6.dp))
                        Text("Your colour · ${user?.color ?: ""}", style = MaterialTheme.typography.bodySmall)
                    }
                }
            }
            Spacer(Modifier.height(24.dp))

            Text("Name", style = MaterialTheme.typography.titleSmall, color = Tokens.text)
            Spacer(Modifier.height(6.dp))
            ShoutTextField(
                name, { name = it.take(40) }, Modifier.fillMaxWidth(),
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words),
            )
            Spacer(Modifier.height(8.dp))
            PrimaryButton(
                "Save name", loading = saving, enabled = name.isNotBlank() && name.trim() != user?.name,
                modifier = Modifier.fillMaxWidth(),
                onClick = {
                    saving = true
                    scope.launch {
                        runCatching { c.api.updateMe(name = name.trim()) }
                            .onSuccess { c.session.setUser(it); toaster.show("✓ Saved") }
                            .onFailure { toaster.show(it.message ?: "Couldn't save", error = true) }
                        saving = false
                    }
                },
            )
            Spacer(Modifier.height(24.dp))

            ShoutCard(Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                Column {
                    Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("Notifications", style = MaterialTheme.typography.titleSmall, color = Tokens.text)
                            Text(
                                when {
                                    !Push.available -> "Push isn't set up in this build (see README). In-app updates still work."
                                    !permissionGranted -> "Blocked by Android — tap to allow"
                                    else -> "Messages when you're away, and reminders meant for you"
                                },
                                style = MaterialTheme.typography.bodySmall,
                            )
                        }
                        Switch(
                            checked = session?.notifications == true,
                            colors = SwitchDefaults.colors(checkedTrackColor = Tokens.accent),
                            onCheckedChange = { on ->
                                scope.launch {
                                    c.session.setNotifications(on)
                                    if (on) {
                                        if (Build.VERSION.SDK_INT >= 33 && !permissionGranted) permission.launch(Manifest.permission.POST_NOTIFICATIONS)
                                        Push.register(ctx.applicationContext) { t -> c.scope.launch { runCatching { c.api.registerDevice(t) } } }
                                    } else {
                                        Push.currentToken()?.let { t -> runCatching { c.api.unregisterDevice(t) } }
                                        Push.unregister()
                                    }
                                }
                            },
                        )
                    }
                    HorizontalDivider(color = Tokens.border)
                    Row(
                        Modifier.fillMaxWidth().clickable { showServer = true }.padding(16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text("Server", style = MaterialTheme.typography.titleSmall, color = Tokens.text)
                            Text(c.api.baseUrl, style = MaterialTheme.typography.bodySmall)
                        }
                        Text("Change", color = Tokens.accent, style = MaterialTheme.typography.labelLarge)
                    }
                }
            }
            Spacer(Modifier.height(16.dp))
            ShoutCard(Modifier.fillMaxWidth(), onClick = { confirmSignOut = true }) {
                Text("Sign out", color = Tokens.bad, style = MaterialTheme.typography.titleSmall)
            }
            Spacer(Modifier.height(24.dp))
            Text("Shout ${BuildConfig.VERSION_NAME} · test build", style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.align(Alignment.CenterHorizontally))
        }
    }

    if (showServer) ServerDialog(onDismiss = { showServer = false })

    if (confirmSignOut) AlertDialog(
        onDismissRequest = { confirmSignOut = false },
        title = { Text("Sign out?") },
        text = { Text("This forgets your token on this phone. There's no account recovery in this test build — you'll come back as a new person, and need fresh invites to your groups.") },
        confirmButton = {
            TextButton(onClick = {
                confirmSignOut = false
                scope.launch {
                    Push.currentToken()?.let { t -> runCatching { c.api.unregisterDevice(t) } }
                    Push.unregister()
                    c.hub.closeAll()
                    c.session.signOut()
                }
            }) { Text("Sign out", color = Tokens.bad) }
        },
        dismissButton = { TextButton(onClick = { confirmSignOut = false }) { Text("Cancel") } },
    )
}
