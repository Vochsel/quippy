package com.example.shout.ui.actions

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TimePicker
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.shout.data.Media
import com.example.shout.data.Member
import com.example.shout.data.Space
import com.example.shout.data.Tool
import com.example.shout.ui.chat.MediaThumb
import com.example.shout.ui.components.Avatar
import com.example.shout.ui.components.Capsule
import com.example.shout.ui.components.ErrorBanner
import com.example.shout.ui.components.PrimaryButton
import com.example.shout.ui.components.ShoutTextField
import com.example.shout.ui.theme.Radius
import com.example.shout.ui.theme.Tokens
import com.example.shout.util.Haptics
import com.example.shout.util.Time
import com.example.shout.util.arr
import com.example.shout.util.bool
import com.example.shout.util.double
import com.example.shout.util.int
import com.example.shout.util.long
import com.example.shout.util.obj
import com.example.shout.util.str
import com.example.shout.util.toolIconEmoji
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZoneOffset

/** One property of a tool's params schema (APPS.md "Params: the JSON Schema subset"). */
data class FieldSpec(
    val key: String,
    val schema: JsonObject,
    val required: Boolean,
) {
    val type: String = schema["type"].str() ?: "string"
    val format: String? = schema["format"].str()
    val title: String = schema["title"].str() ?: key.replace('_', ' ').replaceFirstChar { it.uppercase() }
    val description: String? = schema["description"].str()
    val enum: List<JsonElement>? = schema["enum"].arr()?.toList()
    val enumTitles: List<String>? = schema["enumTitles"].arr()?.mapNotNull { it.str() }
    val minimum: Double? = schema["minimum"].double()
    val maximum: Double? = schema["maximum"].double()
    val maxLength: Int? = schema["maxLength"].int()
    val minItems: Int? = schema["minItems"].int()
    val maxItems: Int? = schema["maxItems"].int()
    val default: JsonElement? = schema["default"]
    val items: JsonObject? = schema["items"].obj()
    val itemType: String = items?.get("type").str() ?: "string"
    val itemEnum: List<JsonElement>? = items?.get("enum").arr()?.toList()
    val itemEnumTitles: List<String>? = items?.get("enumTitles").arr()?.mapNotNull { it.str() }

    val isMember get() = format == "member" || (type == "array" && items?.get("format").str() == "member")
    val isMedia get() = format == "media-url"
    val isDateTime get() = format == "date-time"
    val isMultiline get() = format == "multiline"
}

fun parseFields(params: JsonObject?): List<FieldSpec> {
    val props = params?.get("properties").obj() ?: return emptyList()
    val req = params?.get("required").arr()?.mapNotNull { it.str() }?.toSet() ?: emptySet()
    return props.entries.mapNotNull { (k, v) -> (v as? JsonObject)?.let { FieldSpec(k, it, k in req) } }
}

private fun JsonElement?.isEmptyValue(): Boolean = when (this) {
    null, JsonNull -> true
    is JsonPrimitive -> isString && content.isBlank()
    is JsonArray -> isEmpty()
    else -> false
}

private fun initialValue(f: FieldSpec, meId: String?): JsonElement? = when {
    f.default != null && f.default !is JsonNull -> f.default
    f.isMember && f.type != "array" && !f.required && meId != null -> JsonPrimitive(meId)
    f.type == "boolean" -> JsonPrimitive(false)
    (f.type == "integer" || f.type == "number") && !f.isDateTime && f.required ->
        JsonPrimitive((f.minimum ?: 0.0).let { if (f.type == "integer") it.toLong() else it })
    else -> null
}

/** Client-side checks mirroring what the server validates. */
private fun validate(f: FieldSpec, v: JsonElement?): String? {
    if (v.isEmptyValue()) return if (f.required) "Required" else null
    when (f.type) {
        "integer", "number" -> if (!f.isDateTime) {
            val d = v.double() ?: return "Enter a number"
            if (f.type == "integer" && d != Math.floor(d)) return "Whole numbers only"
            f.minimum?.let { if (d < it) return "At least ${fmtNum(it)}" }
            f.maximum?.let { if (d > it) return "At most ${fmtNum(it)}" }
        }
        "string" -> f.maxLength?.let { max -> if ((v.str()?.length ?: 0) > max) return "Max $max characters" }
        "array" -> {
            val n = v.arr()?.size ?: 0
            f.minItems?.let { if (n < it) return "Pick at least $it" }
            f.maxItems?.let { if (n > it) return "Pick at most $it" }
        }
    }
    return null
}

private fun fmtNum(d: Double) = if (d == Math.floor(d)) d.toLong().toString() else d.toString()

/**
 * The action form sheet: title and description, one native control per param,
 * **Do it**, and the server's error inline.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ActionFormSheet(
    tool: Tool,
    space: Space?,
    members: List<Member>,
    meId: String?,
    upload: suspend (Uri, (Float) -> Unit) -> Media,
    onSubmit: (JsonObject, (String?) -> Unit) -> Unit,
    onDismiss: () -> Unit,
) {
    val fields = remember(tool) { parseFields(tool.params) }
    val values = remember(tool) { mutableStateMapOf<String, JsonElement?>().apply { fields.forEach { put(it.key, initialValue(it, meId)) } } }
    val errors = remember(tool) { mutableStateMapOf<String, String>() }
    var serverError by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var uploading by remember { mutableIntStateOf(0) }
    val view = LocalView.current
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheet, containerColor = Tokens.bg) {
        Column(
            Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .imePadding()
                .navigationBarsPadding()
                .padding(horizontal = 20.dp)
                .padding(bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(toolIconEmoji(tool.icon), fontSize = 26.sp)
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text(tool.displayTitle, style = MaterialTheme.typography.titleLarge, color = Tokens.text)
                    if (space != null && !space.isLounge) Text("${space.emoji} ${space.name}", style = MaterialTheme.typography.bodySmall)
                }
            }
            if (tool.description.isNotBlank()) {
                Text(tool.description, style = MaterialTheme.typography.bodyMedium, color = Tokens.muted)
            }

            fields.forEach { f ->
                FieldControl(
                    f, values[f.key], members, meId, upload,
                    onUploading = { uploading += if (it) 1 else -1 },
                    error = errors[f.key],
                ) { v ->
                    values[f.key] = v
                    errors.remove(f.key)
                    serverError = null
                }
            }

            serverError?.let { ErrorBanner(it) }
            PrimaryButton(
                if (uploading > 0) "Uploading…" else "Do it",
                enabled = uploading == 0,
                loading = busy,
                modifier = Modifier.fillMaxWidth(),
                onClick = {
                    errors.clear()
                    fields.forEach { f -> validate(f, values[f.key])?.let { errors[f.key] = it } }
                    if (errors.isNotEmpty()) {
                        Haptics.error(view)
                        return@PrimaryButton
                    }
                    val params = JsonObject(fields.mapNotNull { f -> values[f.key]?.takeUnless { it.isEmptyValue() }?.let { f.key to it } }.toMap())
                    busy = true
                    onSubmit(params) { err ->
                        busy = false
                        if (err == null) {
                            onDismiss()
                        } else {
                            Haptics.error(view)
                            serverError = err
                        }
                    }
                },
            )
        }
    }
}

@Composable
private fun FieldLabel(f: FieldSpec, error: String?) {
    Column {
        Text(f.title + if (f.required) "" else "  (optional)", style = MaterialTheme.typography.titleSmall, color = Tokens.text)
        f.description?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
        error?.let { Text(it, style = MaterialTheme.typography.bodySmall.copy(color = Tokens.bad)) }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun FieldControl(
    f: FieldSpec,
    value: JsonElement?,
    members: List<Member>,
    meId: String?,
    upload: suspend (Uri, (Float) -> Unit) -> Media,
    onUploading: (Boolean) -> Unit,
    error: String?,
    onChange: (JsonElement?) -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        when {
            f.isMember && f.type == "array" -> {
                FieldLabel(f, error)
                val selected = value.arr()?.mapNotNull { it.str() }?.toSet() ?: emptySet()
                MemberChips(members, meId, selected) { id ->
                    val next = if (id in selected) selected - id else selected + id
                    onChange(JsonArray(members.map { it.id }.filter { it in next }.map { JsonPrimitive(it) }))
                }
            }
            f.isMember -> {
                FieldLabel(f, error)
                val sel = value.str()
                MemberChips(members, meId, setOfNotNull(sel)) { id ->
                    onChange(if (id == sel && !f.required) null else JsonPrimitive(id))
                }
            }
            f.isMedia -> {
                FieldLabel(f, error)
                MediaField(value.str(), upload, onUploading, onChange)
            }
            f.isDateTime -> {
                FieldLabel(f, error)
                DateTimeField(f, value, onChange)
            }
            f.type == "boolean" -> {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) { FieldLabel(f, error) }
                    Switch(
                        checked = value.bool() == true, onCheckedChange = { onChange(JsonPrimitive(it)) },
                        colors = SwitchDefaults.colors(checkedTrackColor = Tokens.accent),
                    )
                }
            }
            f.enum != null && f.type != "array" -> {
                FieldLabel(f, error)
                EnumField(f.enum, f.enumTitles, value, f.required, onChange)
            }
            f.type == "integer" -> {
                FieldLabel(f, error)
                Stepper(f, value, onChange)
            }
            f.type == "number" -> {
                FieldLabel(f, error)
                var text by remember { mutableStateOf(value.double()?.let(::fmtNum) ?: "") }
                ShoutTextField(
                    value = text,
                    onValueChange = { t ->
                        text = t.filter { it.isDigit() || it == '.' || it == '-' }
                        onChange(text.toDoubleOrNull()?.let { JsonPrimitive(it) })
                    },
                    modifier = Modifier.fillMaxWidth(),
                    placeholder = listOfNotNull(f.minimum?.let { "min ${fmtNum(it)}" }, f.maximum?.let { "max ${fmtNum(it)}" }).joinToString(" · ").ifBlank { null },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
                )
            }
            f.type == "array" -> {
                FieldLabel(f, error)
                ArrayField(f, value, onChange)
            }
            else -> {
                FieldLabel(f, error)
                val text = value.str() ?: ""
                ShoutTextField(
                    value = text,
                    onValueChange = { t ->
                        val v = f.maxLength?.let { t.take(it) } ?: t
                        onChange(if (v.isEmpty()) null else JsonPrimitive(v))
                    },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = !f.isMultiline,
                    minLines = if (f.isMultiline) 4 else 1,
                    supporting = f.maxLength?.let { "${text.length}/$it" },
                )
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun MemberChips(members: List<Member>, meId: String?, selected: Set<String>, onToggle: (String) -> Unit) {
    val view = LocalView.current
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        members.forEach { m ->
            val on = m.id in selected
            Row(
                Modifier
                    .clip(Radius.capsule)
                    .background(if (on) Tokens.accent.copy(alpha = 0.14f) else Tokens.surface)
                    .border(if (on) 2.dp else 1.dp, if (on) Tokens.accent else Tokens.border, Radius.capsule)
                    .clickable { Haptics.light(view); onToggle(m.id) }
                    .padding(start = 4.dp, end = 12.dp, top = 4.dp, bottom = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Avatar(m.name, m.color, m.avatarUrl, 28.dp)
                Spacer(Modifier.width(6.dp))
                Text(if (m.id == meId) "${m.name} (me)" else m.name, style = MaterialTheme.typography.labelMedium, color = Tokens.text)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun EnumField(options: List<JsonElement>, titles: List<String>?, value: JsonElement?, required: Boolean, onChange: (JsonElement?) -> Unit) {
    fun label(i: Int) = titles?.getOrNull(i) ?: options[i].str() ?: options[i].toString()
    val selected = options.indexOfFirst { it == value || it.str() == value.str() }
    if (options.size <= 4) {
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
            options.forEachIndexed { i, opt ->
                SegmentedButton(
                    selected = i == selected,
                    onClick = { onChange(if (i == selected && !required) null else opt) },
                    shape = SegmentedButtonDefaults.itemShape(i, options.size),
                    colors = SegmentedButtonDefaults.colors(
                        activeContainerColor = Tokens.accent.copy(alpha = 0.16f), activeContentColor = Tokens.text,
                        activeBorderColor = Tokens.accent, inactiveBorderColor = Tokens.border,
                        inactiveContainerColor = Tokens.surface,
                    ),
                ) { Text(label(i), maxLines = 1) }
            }
        }
    } else {
        var open by remember { mutableStateOf(false) }
        Box {
            Row(
                Modifier
                    .fillMaxWidth()
                    .clip(Radius.input)
                    .background(Tokens.surface)
                    .border(1.dp, Tokens.border, Radius.input)
                    .clickable { open = true }
                    .padding(horizontal = 14.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(if (selected >= 0) label(selected) else "Choose…", color = if (selected >= 0) Tokens.text else Tokens.muted,
                    modifier = Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
                Icon(Icons.Filled.ArrowDropDown, contentDescription = null, tint = Tokens.muted)
            }
            DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
                options.forEachIndexed { i, opt ->
                    DropdownMenuItem(text = { Text(label(i)) }, onClick = { onChange(opt); open = false })
                }
            }
        }
    }
}

@Composable
private fun Stepper(f: FieldSpec, value: JsonElement?, onChange: (JsonElement?) -> Unit) {
    val view = LocalView.current
    val min = f.minimum?.toLong()
    val max = f.maximum?.toLong()
    val cur = value.long()
    fun set(n: Long) {
        var v = n
        if (min != null) v = maxOf(v, min)
        if (max != null) v = minOf(v, max)
        onChange(JsonPrimitive(v))
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        StepButton("−", enabled = cur == null || min == null || cur > min) { Haptics.light(view); set((cur ?: (min ?: 1)) - 1) }
        var text by remember(cur) { mutableStateOf(cur?.toString() ?: "") }
        ShoutTextField(
            value = text,
            onValueChange = { t ->
                text = t.filter { it.isDigit() || it == '-' }.take(12)
                text.toLongOrNull()?.let { onChange(JsonPrimitive(it)) } ?: if (text.isEmpty()) onChange(null) else Unit
            },
            modifier = Modifier.width(110.dp).padding(horizontal = 10.dp),
            placeholder = "–",
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
            textStyle = MaterialTheme.typography.titleLarge.copy(textAlign = TextAlign.Center),
        )
        StepButton("+", enabled = cur == null || max == null || cur < max) { Haptics.light(view); set((cur ?: ((min ?: 1) - 1)) + 1) }
        if (min != null || max != null) {
            Spacer(Modifier.width(12.dp))
            Text(listOfNotNull(min?.let { "min $it" }, max?.let { "max $it" }).joinToString(" · "), style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
private fun StepButton(label: String, enabled: Boolean, onClick: () -> Unit) {
    Box(
        Modifier
            .size(48.dp)
            .clip(CircleShape)
            .background(if (enabled) Tokens.surface else Tokens.surface2)
            .border(1.dp, Tokens.border, CircleShape)
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) { Text(label, fontSize = 22.sp, color = if (enabled) Tokens.text else Tokens.muted, fontWeight = FontWeight.SemiBold) }
}

@Composable
private fun MediaField(url: String?, upload: suspend (Uri, (Float) -> Unit) -> Media, onUploading: (Boolean) -> Unit, onChange: (JsonElement?) -> Unit) {
    val scope = rememberCoroutineScope()
    var progress by remember { mutableStateOf<Float?>(null) }
    var media by remember { mutableStateOf<Media?>(null) }
    var err by remember { mutableStateOf<String?>(null) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        err = null
        progress = 0f
        onUploading(true)
        scope.launch {
            runCatching { upload(uri) { progress = it } }
                .onSuccess { m -> media = m; onChange(JsonPrimitive(m.url)) }
                .onFailure { e -> err = e.message ?: "Upload failed" }
            progress = null
            onUploading(false)
        }
    }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        val m = media
        if (m != null && url != null) {
            Box {
                MediaThumb(m, Modifier.widthIn(max = 220.dp))
                IconButton(
                    onClick = { media = null; onChange(null) },
                    modifier = Modifier.align(Alignment.TopEnd).padding(4.dp).size(28.dp).clip(CircleShape).background(Tokens.surface),
                ) { Icon(Icons.Filled.Close, contentDescription = "Remove", tint = Tokens.text, modifier = Modifier.size(16.dp)) }
            }
        }
        Row(
            Modifier
                .clip(Radius.input)
                .background(Tokens.surface)
                .border(1.dp, Tokens.border, Radius.input)
                .clickable(enabled = progress == null) {
                    picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo))
                }
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val p = progress
            if (p != null) {
                CircularProgressIndicator(progress = { p }, modifier = Modifier.size(20.dp), color = Tokens.accent, strokeWidth = 2.dp)
                Spacer(Modifier.width(10.dp))
                Text("Uploading ${(p * 100).toInt()}%", color = Tokens.text)
            } else {
                Text("📷", fontSize = 18.sp)
                Spacer(Modifier.width(10.dp))
                Text(if (url == null) "Choose a photo or video" else "Choose a different one", color = Tokens.text)
            }
        }
        err?.let { Text(it, style = MaterialTheme.typography.bodySmall.copy(color = Tokens.bad)) }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DateTimeField(f: FieldSpec, value: JsonElement?, onChange: (JsonElement?) -> Unit) {
    val zone = ZoneId.systemDefault()
    val ms: Long? = value.long() ?: value.str()?.let { runCatching { Instant.parse(it).toEpochMilli() }.getOrNull() }
    var showDate by remember { mutableStateOf(false) }
    var pickedDate by remember { mutableStateOf<LocalDate?>(null) }

    fun emit(epochMs: Long) {
        onChange(if (f.type == "string") JsonPrimitive(Instant.ofEpochMilli(epochMs).toString()) else JsonPrimitive(epochMs))
    }

    Row(
        Modifier
            .fillMaxWidth()
            .clip(Radius.input)
            .background(Tokens.surface)
            .border(1.dp, Tokens.border, Radius.input)
            .clickable { showDate = true }
            .padding(horizontal = 14.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text("📅", fontSize = 18.sp)
        Spacer(Modifier.width(10.dp))
        Text(ms?.let { Time.full(it) } ?: "Pick a date and time", color = if (ms != null) Tokens.text else Tokens.muted,
            style = MaterialTheme.typography.bodyLarge)
    }

    if (showDate) {
        val initialUtc = (ms?.let { Instant.ofEpochMilli(it).atZone(zone).toLocalDate() } ?: LocalDate.now(zone))
            .atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
        val state = rememberDatePickerState(initialSelectedDateMillis = initialUtc)
        DatePickerDialog(
            onDismissRequest = { showDate = false },
            confirmButton = {
                TextButton(onClick = {
                    showDate = false
                    pickedDate = state.selectedDateMillis?.let { Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate() }
                }) { Text("Next") }
            },
            dismissButton = { TextButton(onClick = { showDate = false }) { Text("Cancel") } },
        ) { DatePicker(state = state) }
    }

    val date = pickedDate
    if (date != null) {
        val initial = ms?.let { Instant.ofEpochMilli(it).atZone(zone).toLocalTime() } ?: LocalTime.of(18, 0)
        val tState = rememberTimePickerState(initialHour = initial.hour, initialMinute = initial.minute)
        AlertDialog(
            onDismissRequest = { pickedDate = null },
            title = { Text("Time") },
            text = { TimePicker(state = tState) },
            confirmButton = {
                TextButton(onClick = {
                    emit(date.atTime(tState.hour, tState.minute).atZone(zone).toInstant().toEpochMilli())
                    pickedDate = null
                }) { Text("Done") }
            },
            dismissButton = { TextButton(onClick = { pickedDate = null }) { Text("Cancel") } },
        )
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ArrayField(f: FieldSpec, value: JsonElement?, onChange: (JsonElement?) -> Unit) {
    val list = value.arr()?.toList() ?: emptyList()
    val view = LocalView.current
    if (f.itemEnum != null) {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            f.itemEnum.forEachIndexed { i, opt ->
                val on = list.any { it == opt || it.str() == opt.str() }
                Capsule(
                    f.itemEnumTitles?.getOrNull(i) ?: opt.str() ?: opt.toString(),
                    selected = on,
                    onClick = {
                        Haptics.light(view)
                        val next = if (on) list.filterNot { it == opt || it.str() == opt.str() } else list + opt
                        onChange(JsonArray(next))
                    },
                )
            }
        }
        return
    }
    var draft by remember { mutableStateOf("") }
    val numeric = f.itemType == "number" || f.itemType == "integer"
    fun add() {
        val t = draft.trim()
        if (t.isEmpty()) return
        val el = when (f.itemType) {
            "integer" -> t.toLongOrNull()?.let { JsonPrimitive(it) }
            "number" -> t.toDoubleOrNull()?.let { JsonPrimitive(it) }
            else -> JsonPrimitive(t)
        } ?: return
        if (f.maxItems != null && list.size >= f.maxItems) return
        onChange(JsonArray(list + el))
        draft = ""
    }
    if (list.isNotEmpty()) {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            list.forEachIndexed { i, el ->
                Row(
                    Modifier.clip(Radius.capsule).background(Tokens.surface2).padding(start = 12.dp, end = 4.dp, top = 4.dp, bottom = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(el.str() ?: el.toString(), style = MaterialTheme.typography.labelMedium, color = Tokens.text)
                    Icon(Icons.Filled.Close, contentDescription = "Remove", tint = Tokens.muted,
                        modifier = Modifier.size(24.dp).clip(CircleShape).clickable {
                            onChange(JsonArray(list.filterIndexed { j, _ -> j != i }).takeIf { it.isNotEmpty() })
                        }.padding(4.dp))
                }
            }
        }
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        ShoutTextField(
            value = draft, onValueChange = { draft = it },
            modifier = Modifier.weight(1f),
            placeholder = "Add…",
            keyboardOptions = KeyboardOptions(keyboardType = if (numeric) KeyboardType.Number else KeyboardType.Text),
        )
        IconButton(onClick = { add() }) { Icon(Icons.Filled.Add, contentDescription = "Add", tint = Tokens.accent) }
    }
}

/** For a quick header in other screens: does this tool need a form? */
fun Tool.needsForm(): Boolean = parseFields(params).isNotEmpty()
