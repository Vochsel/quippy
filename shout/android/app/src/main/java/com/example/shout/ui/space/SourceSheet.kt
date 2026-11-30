package com.example.shout.ui.space

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.shout.data.AppSource
import com.example.shout.data.ShoutException
import com.example.shout.data.Space
import com.example.shout.ui.LocalContainer
import com.example.shout.ui.components.Capsule
import com.example.shout.ui.components.ErrorBanner
import com.example.shout.ui.theme.Radius
import com.example.shout.ui.theme.Tokens
import com.example.shout.util.Share
import com.example.shout.util.str

/** AGENT.md: the space's app code (`GET …/spaces/:sid/source`): logic and html, monospaced and scrollable. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SourceSheet(gid: String, space: Space, onDismiss: () -> Unit) {
    val c = LocalContainer.current
    val ctx = LocalContext.current
    var source by remember { mutableStateOf<AppSource?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var tab by rememberSaveable { mutableStateOf("logic") }
    var attempt by remember { mutableIntStateOf(0) }

    LaunchedEffect(gid, space.id, space.app?.version, attempt) {
        error = null
        runCatching { c.api.source(gid, space.id) }
            .onSuccess { source = it }
            .onFailure { e ->
                error = if ((e as? ShoutException)?.code == 404) "This server doesn't share app source yet." else e.message ?: "Couldn't load the source"
            }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = Tokens.bg,
    ) {
        Column(Modifier.fillMaxWidth().fillMaxHeight(0.92f).navigationBarsPadding().padding(horizontal = 16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("Source", style = MaterialTheme.typography.headlineMedium, color = Tokens.text)
                    val app = space.app
                    val version = source?.version?.str() ?: app?.version?.toString()
                    Text(
                        listOfNotNull(app?.let { "${it.emoji} ${it.name}" } ?: "${space.emoji} ${space.name}", version?.let { "v$it" })
                            .joinToString(" · "),
                        style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    )
                }
                val text = source?.let { if (tab == "logic") it.logic else it.html }
                if (!text.isNullOrEmpty()) {
                    TextButton(onClick = { Share.copy(ctx, "Shout $tab", text, "Copied") }) { Text("Copy", color = Tokens.accent) }
                }
            }
            Row(Modifier.padding(vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Capsule("Logic", selected = tab == "logic", onClick = { tab = "logic" }, leading = "⚙️")
                Capsule("HTML", selected = tab == "html", onClick = { tab = "html" }, leading = "📄")
            }
            Text(
                if (tab == "logic") "The app's state and actions. It runs on the server in a sandbox."
                else "The pinned page. It can't reach the internet, only this space.",
                style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.padding(bottom = 8.dp),
            )
            Box(
                Modifier
                    .fillMaxWidth()
                    .weight(1f)
                    .padding(bottom = 16.dp)
                    .clip(Radius.input)
                    .background(Tokens.surface2),
            ) {
                val s = source
                when {
                    error != null -> Column(Modifier.padding(12.dp)) {
                        ErrorBanner(error!!, action = "Retry", onAction = { attempt++ })
                    }
                    s == null -> CircularProgressIndicator(Modifier.align(Alignment.Center), color = Tokens.accent)
                    else -> key(tab) {
                        val code = (if (tab == "logic") s.logic else s.html).ifEmpty { "(empty)" }
                        SelectionContainer {
                            Text(
                                code,
                                style = MaterialTheme.typography.bodySmall.copy(
                                    fontFamily = FontFamily.Monospace, color = Tokens.text, fontSize = 12.sp, lineHeight = 17.sp,
                                ),
                                softWrap = false,
                                modifier = Modifier
                                    .fillMaxSize()
                                    .verticalScroll(rememberScrollState())
                                    .horizontalScroll(rememberScrollState())
                                    .padding(12.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}
