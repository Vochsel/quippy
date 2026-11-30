package com.example.shout.ui.components

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextFieldColors
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import com.example.shout.ui.theme.Radius
import com.example.shout.ui.theme.Tokens
import com.example.shout.util.initials
import com.example.shout.util.parseHexColor

/** Initials on the member colour (or their photo). */
@Composable
fun Avatar(name: String, color: String?, avatarUrl: String? = null, size: Dp = 36.dp, modifier: Modifier = Modifier) {
    val bg = parseHexColor(color)
    Box(
        modifier.size(size).clip(CircleShape).background(bg),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            initials(name),
            color = Color.White,
            fontWeight = FontWeight.SemiBold,
            fontSize = (size.value * 0.38f).sp,
            maxLines = 1,
        )
        if (!avatarUrl.isNullOrBlank()) {
            AsyncImage(
                model = avatarUrl, contentDescription = name,
                contentScale = ContentScale.Crop,
                modifier = Modifier.size(size).clip(CircleShape),
            )
        }
    }
}

data class Face(val id: String, val name: String, val color: String?, val avatarUrl: String?)

/** Overlapping avatars with a "+N" tail. */
@Composable
fun FacePile(faces: List<Face>, total: Int = faces.size, size: Dp = 26.dp, max: Int = 5) {
    val shown = faces.take(max)
    val extra = total - shown.size
    Row(verticalAlignment = Alignment.CenterVertically) {
        shown.forEachIndexed { i, f ->
            Avatar(
                f.name, f.color, f.avatarUrl, size,
                Modifier
                    .offset(x = (-8 * i).dp)
                    .border(2.dp, Tokens.surface, CircleShape),
            )
        }
        if (extra > 0) {
            Box(
                Modifier
                    .offset(x = (-8 * shown.size).dp)
                    .size(size)
                    .clip(CircleShape)
                    .background(Tokens.surface2)
                    .border(2.dp, Tokens.surface, CircleShape),
                contentAlignment = Alignment.Center,
            ) { Text("+$extra", fontSize = 10.sp, color = Tokens.muted, fontWeight = FontWeight.SemiBold) }
        }
    }
}

/** Emoji in a soft accent circle. */
@Composable
fun EmojiCircle(emoji: String, size: Dp = 44.dp, tint: Color = Tokens.accent.copy(alpha = 0.12f)) {
    Box(Modifier.size(size).clip(CircleShape).background(tint), contentAlignment = Alignment.Center) {
        Text(emoji, fontSize = (size.value * 0.5f).sp)
    }
}

/** A card: surface colour, radius 18, hairline border. */
@Composable
fun ShoutCard(
    modifier: Modifier = Modifier,
    onClick: (() -> Unit)? = null,
    color: Color = Tokens.surface,
    padding: PaddingValues = PaddingValues(16.dp),
    content: @Composable () -> Unit,
) {
    Surface(
        modifier = modifier
            .clip(Radius.card)
            .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier),
        shape = Radius.card,
        color = color,
        border = BorderStroke(1.dp, Tokens.border),
    ) {
        Box(Modifier.padding(padding)) { content() }
    }
}

@Composable
fun PrimaryButton(
    text: String, onClick: () -> Unit, modifier: Modifier = Modifier,
    enabled: Boolean = true, loading: Boolean = false,
) {
    Button(
        onClick = onClick,
        enabled = enabled && !loading,
        modifier = modifier.height(52.dp),
        shape = Radius.capsule,
        colors = ButtonDefaults.buttonColors(
            containerColor = Tokens.accent, contentColor = Tokens.accentText,
            disabledContainerColor = Tokens.accent.copy(alpha = 0.35f), disabledContentColor = Tokens.accentText.copy(alpha = 0.8f),
        ),
    ) {
        if (loading) {
            CircularProgressIndicator(Modifier.size(20.dp), color = Tokens.accentText, strokeWidth = 2.dp)
        } else {
            Text(text, style = MaterialTheme.typography.labelLarge)
        }
    }
}

@Composable
fun SecondaryButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) {
    OutlinedButton(
        onClick = onClick, enabled = enabled,
        modifier = modifier.height(52.dp),
        shape = Radius.capsule,
        border = BorderStroke(1.dp, Tokens.border),
        colors = ButtonDefaults.outlinedButtonColors(contentColor = Tokens.text),
    ) { Text(text, style = MaterialTheme.typography.labelLarge) }
}

/** A tappable capsule: "⛳ Golf". */
@Composable
fun Capsule(
    text: String, modifier: Modifier = Modifier, selected: Boolean = false,
    enabled: Boolean = true, onClick: (() -> Unit)? = null, leading: String? = null,
) {
    val bg = if (selected) Tokens.accent else Tokens.surface
    val fg = if (selected) Tokens.accentText else Tokens.text
    Row(
        modifier
            .clip(Radius.capsule)
            .background(bg)
            .border(1.dp, if (selected) Tokens.accent else Tokens.border, Radius.capsule)
            .then(if (onClick != null) Modifier.clickable(enabled = enabled, onClick = onClick) else Modifier)
            .padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (leading != null) Text(leading, fontSize = 15.sp)
        Text(text, color = if (enabled) fg else fg.copy(alpha = 0.5f), style = MaterialTheme.typography.labelMedium,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
fun shoutFieldColors(): TextFieldColors = OutlinedTextFieldDefaults.colors(
    focusedBorderColor = Tokens.accent,
    unfocusedBorderColor = Tokens.border,
    focusedContainerColor = Tokens.surface,
    unfocusedContainerColor = Tokens.surface,
    cursorColor = Tokens.accent,
    focusedLabelColor = Tokens.accent,
)

@Composable
fun ShoutTextField(
    value: String, onValueChange: (String) -> Unit, modifier: Modifier = Modifier,
    label: String? = null, placeholder: String? = null, singleLine: Boolean = true,
    minLines: Int = 1, supporting: String? = null, isError: Boolean = false,
    keyboardOptions: androidx.compose.foundation.text.KeyboardOptions = androidx.compose.foundation.text.KeyboardOptions.Default,
    keyboardActions: androidx.compose.foundation.text.KeyboardActions = androidx.compose.foundation.text.KeyboardActions.Default,
    textStyle: androidx.compose.ui.text.TextStyle = MaterialTheme.typography.bodyLarge,
) {
    OutlinedTextField(
        value = value, onValueChange = onValueChange, modifier = modifier,
        label = label?.let { { Text(it) } },
        placeholder = placeholder?.let { { Text(it, color = Tokens.muted) } },
        singleLine = singleLine, minLines = minLines,
        supportingText = supporting?.let { { Text(it, color = if (isError) Tokens.bad else Tokens.muted) } },
        isError = isError,
        shape = Radius.input,
        colors = shoutFieldColors(),
        keyboardOptions = keyboardOptions,
        keyboardActions = keyboardActions,
        textStyle = textStyle,
    )
}

@Composable
fun SectionTitle(text: String, modifier: Modifier = Modifier, trailing: (@Composable () -> Unit)? = null) {
    Row(modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(text, style = MaterialTheme.typography.titleLarge, color = Tokens.text, modifier = Modifier.weight(1f))
        trailing?.invoke()
    }
}

/** Friendly one-liner instead of a blank screen. */
@Composable
fun EmptyLine(emoji: String, text: String, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Text(emoji, fontSize = 36.sp)
        Spacer(Modifier.height(8.dp))
        Text(text, color = Tokens.muted, style = MaterialTheme.typography.bodyMedium, textAlign = TextAlign.Center)
    }
}

@Composable
fun ErrorBanner(text: String, modifier: Modifier = Modifier, action: String? = null, onAction: (() -> Unit)? = null) {
    Row(
        modifier
            .fillMaxWidth()
            .clip(Radius.input)
            .background(Tokens.bad.copy(alpha = 0.10f))
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text, color = Tokens.bad, style = MaterialTheme.typography.bodySmall.copy(color = Tokens.bad), modifier = Modifier.weight(1f))
        if (action != null && onAction != null) {
            Spacer(Modifier.width(8.dp))
            Text(action, color = Tokens.bad, fontWeight = FontWeight.SemiBold, fontSize = 13.sp,
                modifier = Modifier.clip(Radius.capsule).clickable(onClick = onAction).padding(6.dp))
        }
    }
}

@Composable
fun Grabber(modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().padding(vertical = 8.dp), contentAlignment = Alignment.Center) {
        Box(Modifier.width(36.dp).height(5.dp).clip(Radius.capsule).background(Tokens.border))
    }
}

@Composable
fun Dot(color: Color, size: Dp = 8.dp, modifier: Modifier = Modifier) {
    Box(modifier.size(size).clip(CircleShape).background(color))
}
