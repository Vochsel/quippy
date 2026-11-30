package com.example.shout.util

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale

object Time {
    private val zone: ZoneId get() = ZoneId.systemDefault()
    // Built per use so a locale change while running is picked up.
    private val dayFmt get() = DateTimeFormatter.ofPattern("EEE d MMM", Locale.getDefault())
    private val dayYearFmt get() = DateTimeFormatter.ofPattern("EEE d MMM yyyy", Locale.getDefault())
    private val weekdayFmt get() = DateTimeFormatter.ofPattern("EEE", Locale.getDefault())
    private val fullFmt get() = DateTimeFormatter.ofPattern("EEE d MMM, h:mm a", Locale.getDefault())

    fun localDate(ms: Long): LocalDate = Instant.ofEpochMilli(ms).atZone(zone).toLocalDate()

    /** "6pm", "6:30pm". */
    fun clock(ms: Long): String {
        val t = Instant.ofEpochMilli(ms).atZone(zone)
        val h = if (t.hour % 12 == 0) 12 else t.hour % 12
        val ampm = if (t.hour < 12) "am" else "pm"
        return if (t.minute == 0) "$h$ampm" else "$h:${"%02d".format(t.minute)}$ampm"
    }

    /** Day separator label: "Today", "Yesterday", "Sat 29 Nov". */
    fun dayLabel(ms: Long): String {
        val d = localDate(ms)
        val today = LocalDate.now(zone)
        return when {
            d == today -> "Today"
            d == today.minusDays(1) -> "Yesterday"
            d.year == today.year -> d.format(dayFmt)
            else -> d.format(dayYearFmt)
        }
    }

    fun full(ms: Long): String = Instant.ofEpochMilli(ms).atZone(zone).format(fullFmt)

    /** Due dates: "today 6pm", "tomorrow 9am", "Sun 6pm", "3 Dec", "2h overdue". */
    fun due(ms: Long, now: Long = System.currentTimeMillis()): String {
        if (ms < now) {
            val mins = (now - ms) / 60_000
            return when {
                mins < 60 -> "due now"
                mins < 60 * 24 -> "${mins / 60}h overdue"
                else -> "${mins / (60 * 24)}d overdue"
            }
        }
        val d = localDate(ms)
        val today = LocalDate.now(zone)
        val days = ChronoUnit.DAYS.between(today, d)
        return when {
            days == 0L -> "today ${clock(ms)}"
            days == 1L -> "tomorrow ${clock(ms)}"
            days < 7 -> "${d.format(weekdayFmt)} ${clock(ms)}"
            else -> d.format(dayFmt)
        }
    }

    /** "now", "5m", "3h", "Sat". */
    fun ago(ms: Long, now: Long = System.currentTimeMillis()): String {
        val s = (now - ms) / 1000
        return when {
            s < 60 -> "now"
            s < 3600 -> "${s / 60}m"
            s < 86_400 -> "${s / 3600}h"
            s < 7 * 86_400 -> localDate(ms).format(weekdayFmt)
            else -> localDate(ms).format(dayFmt)
        }
    }
}
