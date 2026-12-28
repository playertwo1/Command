package br.com.guimaraesdona.companion

import android.view.KeyEvent
import org.json.JSONObject

/**
 * Pure Kotlin mapper that parses JSON frames from `/api/v1/remote-keyboard/ws`
 * into concrete IME actions so key mapping can be unit-tested on the JVM.
 */
object RemoteKeyboardKeyMapper {
    sealed class Action {
        data class CommitText(val text: String) : Action()
        data object Backspace : Action()
        data object Enter : Action()
        data class SendKeyCode(val keyCode: Int, val metaState: Int = 0) : Action()
        data class ContextMenuAction(val id: Int) : Action()
        data object Ignored : Action()
    }

    const val MAX_TEXT_LENGTH = 512

    fun parseJson(raw: String): Action {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return Action.Ignored
        val json = try {
            JSONObject(trimmed)
        } catch (_: Exception) {
            return Action.Ignored
        }

        val type = json.optString("type", "").trim().lowercase()
        val shift = json.optBoolean("shift", false)
        val ctrl = json.optBoolean("ctrl", false)
        val alt = json.optBoolean("alt", false)
        val meta = (if (shift) KeyEvent.META_SHIFT_ON else 0) or
            (if (ctrl) KeyEvent.META_CTRL_ON else 0) or
            (if (alt) KeyEvent.META_ALT_ON else 0)

        return when (type) {
            "text" -> {
                val text = json.optString("text", "")
                if (text.isEmpty()) Action.Ignored
                else Action.CommitText(if (text.length > MAX_TEXT_LENGTH) text.substring(0, MAX_TEXT_LENGTH) else text)
            }
            "backspace" -> Action.Backspace
            "enter" -> Action.Enter
            "key" -> mapSpecialKey(json.optString("key", "").trim().lowercase(), meta)
            else -> Action.Ignored
        }
    }

    fun mapSpecialKey(key: String, metaState: Int = 0): Action = when (key) {
        "backspace" -> Action.Backspace
        "enter", "return" -> Action.Enter
        "tab" -> Action.SendKeyCode(KeyEvent.KEYCODE_TAB, metaState)
        "escape", "esc" -> Action.SendKeyCode(KeyEvent.KEYCODE_ESCAPE, metaState)
        "left" -> Action.SendKeyCode(KeyEvent.KEYCODE_DPAD_LEFT, metaState)
        "right" -> Action.SendKeyCode(KeyEvent.KEYCODE_DPAD_RIGHT, metaState)
        "up" -> Action.SendKeyCode(KeyEvent.KEYCODE_DPAD_UP, metaState)
        "down" -> Action.SendKeyCode(KeyEvent.KEYCODE_DPAD_DOWN, metaState)
        "home" -> Action.SendKeyCode(KeyEvent.KEYCODE_MOVE_HOME, metaState)
        "end" -> Action.SendKeyCode(KeyEvent.KEYCODE_MOVE_END, metaState)
        "delete", "del" -> Action.SendKeyCode(KeyEvent.KEYCODE_FORWARD_DEL, metaState)
        "select_all" -> Action.ContextMenuAction(android.R.id.selectAll)
        "copy" -> Action.ContextMenuAction(android.R.id.copy)
        "paste" -> Action.ContextMenuAction(android.R.id.paste)
        "cut" -> Action.ContextMenuAction(android.R.id.cut)
        else -> Action.Ignored
    }
}
