package com.example.shout.ui.space

import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.example.shout.ui.components.Grabber
import com.example.shout.ui.theme.Tokens
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlin.math.abs

enum class Detent { Peek, Half, Full }

/** DESIGN.md: peek ≈ 150 dp. */
val PeekHeight: Dp = 150.dp

/**
 * State for the persistent chat sheet with three detents (peek / half / full).
 * Heights are in px, measured from the top of the keyboard / navigation bar.
 */
@Stable
class ChatSheetState(initial: Detent) {
    var target by mutableStateOf(initial)
        private set
    var height by mutableFloatStateOf(-1f)
        private set
    private var peek = 0f
    private var half = 0f
    private var full = 0f
    private var anim: Job? = null
    private var dragging = false

    fun heightOf(d: Detent) = when (d) {
        Detent.Peek -> peek
        Detent.Half -> half
        Detent.Full -> full
    }

    /** 0 at peek → 1 at half. */
    val toHalf: Float get() = if (half <= peek) 1f else ((height - peek) / (half - peek)).coerceIn(0f, 1f)

    /** 0 at half → 1 at full. */
    val toFull: Float get() = if (full <= half) 0f else ((height - half) / (full - half)).coerceIn(0f, 1f)

    fun layout(peekPx: Float, halfPx: Float, fullPx: Float) {
        val changed = peekPx != peek || halfPx != half || fullPx != full
        peek = peekPx
        half = halfPx.coerceAtLeast(peekPx)
        full = fullPx.coerceAtLeast(half)
        if (height < 0 || (changed && anim?.isActive != true && !dragging)) height = heightOf(target)
    }

    fun animateTo(d: Detent, scope: CoroutineScope) {
        target = d
        anim?.cancel()
        val from = height
        val to = heightOf(d)
        anim = scope.launch {
            animate(from, to, animationSpec = spring(dampingRatio = 0.86f, stiffness = Spring.StiffnessMediumLow)) { v, _ -> height = v }
        }
    }

    fun dragBy(deltaY: Float) {
        anim?.cancel()
        dragging = true
        height = (height - deltaY).coerceIn(peek, full)
    }

    /** Fling or release: pick the next detent in the fling direction, else the nearest. */
    fun settle(velocityY: Float, scope: CoroutineScope) {
        dragging = false
        val order = listOf(Detent.Peek, Detent.Half, Detent.Full)
        val nearest = order.minBy { abs(heightOf(it) - height) }
        val next = when {
            velocityY < -1200f -> order.firstOrNull { heightOf(it) > height + 1 } ?: Detent.Full
            velocityY > 1200f -> order.lastOrNull { heightOf(it) < height - 1 } ?: Detent.Peek
            else -> nearest
        }
        animateTo(next, scope)
    }
}

/**
 * The space layout: [page] fills the area; the chat sheet sits on top of it at the bottom.
 * The page stays interactive above the sheet at peek and half (only dimmed slightly at half).
 */
@Composable
fun SpaceSheetScaffold(
    state: ChatSheetState,
    page: @Composable () -> Unit,
    peekLine: @Composable () -> Unit,
    header: @Composable () -> Unit,
    transcript: @Composable (Modifier) -> Unit,
    bottom: @Composable () -> Unit,
    modifier: Modifier = Modifier,
) {
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()
    val bottomInset = WindowInsets.ime.union(WindowInsets.navigationBars).getBottom(density).toFloat()

    BoxWithConstraints(modifier.fillMaxSize()) {
        val total = constraints.maxHeight.toFloat()
        val avail = (total - bottomInset).coerceAtLeast(0f)
        val peekPx = with(density) { PeekHeight.toPx() }.coerceAtMost(avail)
        state.layout(peekPx, avail * 0.55f, avail)

        page()

        // Dim the page as the sheet rises past half. Not a touch target, so the page stays usable.
        val dim = 0.18f * state.toHalf + 0.25f * state.toFull
        if (dim > 0.005f) Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = dim)))

        val sheetHeight = with(density) { (state.height.coerceAtLeast(0f) + bottomInset).toDp() }
        val drag = rememberDraggableState { delta -> state.dragBy(delta) }
        val corner = 22.dp * (1f - state.toFull * 0.6f)
        Surface(
            Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .height(sheetHeight),
            shape = RoundedCornerShape(topStart = corner, topEnd = corner),
            color = Tokens.bg,
            shadowElevation = 16.dp,
            tonalElevation = 0.dp,
        ) {
            Column(Modifier.fillMaxSize()) {
                // Drag handle: grabber + (peek line ↔ header). Tap toggles peek ↔ half.
                Column(
                    Modifier
                        .fillMaxWidth()
                        .draggable(
                            drag, Orientation.Vertical,
                            onDragStopped = { v -> state.settle(v, scope) },
                        )
                        .clickable {
                            state.animateTo(if (state.target == Detent.Peek) Detent.Half else Detent.Peek, scope)
                        },
                ) {
                    Grabber()
                    Box(Modifier.fillMaxWidth().height(30.dp)) {
                        val p = state.toHalf
                        if (p < 0.99f) Box(Modifier.alpha(1f - p)) { peekLine() }
                        if (p > 0.01f) Box(Modifier.alpha(p)) { header() }
                    }
                }
                Box(Modifier.weight(1f).fillMaxWidth()) {
                    if (state.toHalf > 0.02f) transcript(Modifier.fillMaxSize().alpha(state.toHalf))
                }
                bottom()
                Spacer(Modifier.height(with(density) { bottomInset.toDp() }))
            }
        }
    }
}

/** "Sam: lol" — the latest message as one line, for the peek detent. */
@Composable
fun PeekLine(text: String, unread: Boolean) {
    Row(Modifier.fillMaxSize().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
        if (unread) {
            Box(Modifier.size(8.dp).clip(RoundedCornerShape(50)).background(Tokens.accent))
            Spacer(Modifier.width(8.dp))
        }
        Text(text, style = MaterialTheme.typography.bodyMedium, color = if (unread) Tokens.text else Tokens.muted,
            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        Icon(Icons.Filled.KeyboardArrowUp, contentDescription = "Open chat", tint = Tokens.muted)
    }
}

/** Header shown at half/full: title + collapse / expand. */
@Composable
fun SheetHeader(title: String, state: ChatSheetState) {
    val scope = rememberCoroutineScope()
    Row(Modifier.fillMaxSize().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, style = MaterialTheme.typography.titleSmall, color = Tokens.text, modifier = Modifier.weight(1f),
            maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (state.target != Detent.Full) {
            Icon(Icons.Filled.KeyboardArrowUp, contentDescription = "Full screen chat", tint = Tokens.muted,
                modifier = Modifier.clip(RoundedCornerShape(50)).clickable { state.animateTo(Detent.Full, scope) })
            Spacer(Modifier.width(12.dp))
        }
        Icon(Icons.Filled.KeyboardArrowDown, contentDescription = "Collapse chat", tint = Tokens.muted,
            modifier = Modifier.clip(RoundedCornerShape(50)).clickable { state.animateTo(Detent.Peek, scope) })
    }
}
