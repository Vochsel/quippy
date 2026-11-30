package com.example.shout.ui.components

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.example.shout.BuildConfig
import com.example.shout.data.SessionStore
import com.example.shout.data.await
import com.example.shout.ui.LocalContainer
import com.example.shout.ui.theme.Tokens
import kotlinx.coroutines.launch
import okhttp3.Request

/** Settings → Server: edit the base URL, with a quick reachability test. */
@Composable
fun ServerDialog(onDismiss: () -> Unit) {
    val c = LocalContainer.current
    val scope = rememberCoroutineScope()
    var url by remember { mutableStateOf(c.session.baseUrl) }
    var status by remember { mutableStateOf<String?>(null) }
    var ok by remember { mutableStateOf<Boolean?>(null) }
    var testing by remember { mutableStateOf(false) }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Server") },
        text = {
            Column {
                Text(
                    "The Shout server this app talks to. On the Android emulator, your computer is 10.0.2.2.",
                    style = MaterialTheme.typography.bodySmall,
                )
                Spacer(Modifier.height(12.dp))
                ShoutTextField(
                    value = url, onValueChange = { url = it; ok = null; status = null },
                    modifier = Modifier.fillMaxWidth(),
                    label = "Base URL", placeholder = BuildConfig.DEFAULT_BASE_URL,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                )
                status?.let {
                    Spacer(Modifier.height(8.dp))
                    Text(it, color = if (ok == true) Tokens.good else Tokens.bad, style = MaterialTheme.typography.bodySmall)
                }
            }
        },
        confirmButton = {
            TextButton(onClick = {
                scope.launch {
                    val norm = SessionStore.normalizeBaseUrl(url)
                    if (norm != c.session.baseUrl) {
                        c.session.setBaseUrl(norm)
                        c.hub.restartAll()
                    }
                    onDismiss()
                }
            }) { Text("Save") }
        },
        dismissButton = {
            TextButton(enabled = !testing, onClick = {
                testing = true
                status = "Testing…"
                ok = null
                scope.launch {
                    val base = SessionStore.normalizeBaseUrl(url)
                    val result = runCatching {
                        c.http.newCall(Request.Builder().url("$base/api/apps").build()).await().use { it.code }
                    }
                    result.onSuccess { code ->
                        ok = code in 200..299
                        status = if (ok == true) "✓ Shout server found" else "Server answered $code"
                    }.onFailure {
                        ok = false
                        status = "Can't reach $base"
                    }
                    testing = false
                }
            }) { Text("Test") }
        },
    )
}
