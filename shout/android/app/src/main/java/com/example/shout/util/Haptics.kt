package com.example.shout.util

import android.os.Build
import android.view.HapticFeedbackConstants
import android.view.View

/** DESIGN.md: light on chip tap, success on action success, error on rejection. */
object Haptics {
    fun light(view: View) {
        view.performHapticFeedback(
            if (Build.VERSION.SDK_INT >= 27) HapticFeedbackConstants.KEYBOARD_PRESS else HapticFeedbackConstants.KEYBOARD_TAP,
        )
    }

    fun success(view: View) {
        view.performHapticFeedback(
            if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.CONTEXT_CLICK,
        )
    }

    fun error(view: View) {
        view.performHapticFeedback(
            if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.REJECT else HapticFeedbackConstants.LONG_PRESS,
        )
    }

    /** Styles from the mini-app SDK: "light" | "success" | "error". */
    fun perform(view: View, style: String?) = when (style) {
        "success" -> success(view)
        "error" -> error(view)
        else -> light(view)
    }
}
