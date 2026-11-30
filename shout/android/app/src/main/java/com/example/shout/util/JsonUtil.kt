package com.example.shout.util

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull

fun JsonElement?.str(): String? = (this as? JsonPrimitive)?.contentOrNull
fun JsonElement?.long(): Long? = (this as? JsonPrimitive)?.longOrNull ?: (this as? JsonPrimitive)?.doubleOrNull?.toLong()
fun JsonElement?.int(): Int? = (this as? JsonPrimitive)?.intOrNull ?: long()?.toInt()
fun JsonElement?.double(): Double? = (this as? JsonPrimitive)?.doubleOrNull
fun JsonElement?.bool(): Boolean? = (this as? JsonPrimitive)?.booleanOrNull
fun JsonElement?.obj(): JsonObject? = this as? JsonObject
fun JsonElement?.arr(): JsonArray? = this as? JsonArray

/** Compact human text for params: {"hole":3,"strokes":5} → "hole 3 · strokes 5". */
fun describeParams(params: JsonElement?, nameOf: (String) -> String? = { null }): String {
    val o = params as? JsonObject ?: return ""
    return o.entries.joinToString(" · ") { (k, v) ->
        val value = when (v) {
            is JsonPrimitive -> v.contentOrNull?.let { nameOf(it) ?: it } ?: ""
            is JsonArray -> v.joinToString(", ") { e -> (e as? JsonPrimitive)?.contentOrNull?.let { nameOf(it) ?: it } ?: "…" }
            else -> "…"
        }
        "${k.replace('_', ' ')} $value".trim()
    }
}

/** Pretty-printed JSON with 2-space indent (for showing schemas). */
fun prettyJson(e: JsonElement?, indent: String = ""): String = when (e) {
    null, JsonNull -> "null"
    is JsonPrimitive -> e.toString()
    is JsonArray -> if (e.isEmpty()) "[]" else
        e.joinToString(",\n", "[\n", "\n$indent]") { "$indent  " + prettyJson(it, "$indent  ") }
    is JsonObject -> if (e.isEmpty()) "{}" else
        e.entries.joinToString(",\n", "{\n", "\n$indent}") { (k, v) -> "$indent  \"$k\": " + prettyJson(v, "$indent  ") }
}
