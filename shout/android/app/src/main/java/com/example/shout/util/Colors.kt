package com.example.shout.util

import androidx.compose.ui.graphics.Color

/** "#RRGGBB" (or "#AARRGGBB") → Color, with a muted fallback. */
fun parseHexColor(hex: String?, fallback: Color = Color(0xFF7A7065)): Color {
    if (hex.isNullOrBlank()) return fallback
    return try {
        val s = hex.trim().removePrefix("#")
        when (s.length) {
            6 -> Color(0xFF000000 or s.toLong(16))
            8 -> Color(s.toLong(16))
            3 -> Color(0xFF000000 or s.map { "$it$it" }.joinToString("").toLong(16))
            else -> fallback
        }
    } catch (_: NumberFormatException) {
        fallback
    }
}

fun initials(name: String): String {
    val parts = name.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
    return when {
        parts.isEmpty() -> "?"
        parts.size == 1 -> parts[0].take(2).uppercase().let { if (it.length == 2) it[0].toString() + it[1].lowercase() else it }
        else -> (parts[0].take(1) + parts[1].take(1)).uppercase()
    }
}
