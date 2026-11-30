package com.example.shout.ui.components

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.unit.dp
import com.example.shout.ui.theme.Radius
import com.example.shout.ui.theme.Tokens
import kotlinx.coroutines.delay

/** Brief pill toast ("✓ Done"), shown over everything near the top. */
@Stable
class Toaster {
    var message by mutableStateOf<String?>(null)
        private set
    var isError by mutableStateOf(false)
        private set
    private var serial by mutableIntStateOf(0)

    fun show(text: String, error: Boolean = false) {
        message = text
        isError = error
        serial++
    }

    @Composable
    fun Host() {
        val msg = message
        LaunchedEffect(serial) {
            if (msg != null) {
                delay(if (isError) 2800 else 1600)
                message = null
            }
        }
        Box(Modifier.fillMaxSize().statusBarsPadding().padding(top = 12.dp), contentAlignment = Alignment.TopCenter) {
            AnimatedVisibility(visible = msg != null, enter = fadeIn() + scaleIn(initialScale = 0.9f), exit = fadeOut() + scaleOut(targetScale = 0.9f)) {
                Text(
                    msg ?: "",
                    color = if (isError) Tokens.accentText else Tokens.bg,
                    style = MaterialTheme.typography.labelLarge,
                    modifier = Modifier
                        .shadow(8.dp, Radius.capsule)
                        .clip(Radius.capsule)
                        .background(if (isError) Tokens.bad else Tokens.text)
                        .padding(horizontal = 18.dp, vertical = 10.dp),
                )
            }
        }
    }
}

val LocalToaster = staticCompositionLocalOf { Toaster() }
