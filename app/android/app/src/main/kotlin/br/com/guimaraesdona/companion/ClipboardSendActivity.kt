package br.com.guimaraesdona.companion

import android.app.Activity
import android.content.ClipboardManager
import android.content.Context
import android.os.Bundle
import android.widget.Toast

/**
 * Translucent one-shot activity launched from Quick Settings to satisfy
 * Android 10+ window-focus requirements for reading the system clipboard.
 */
class ClipboardSendActivity : Activity() {
    private var handled = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || handled) return
        handled = true

        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
        val clip = clipboard?.primaryClip
        val text = if (clip != null && clip.itemCount > 0) {
            clip.getItemAt(0)?.coerceToText(this)?.toString()
        } else {
            null
        }

        if (text.isNullOrEmpty()) {
            Toast.makeText(
                applicationContext,
                getString(R.string.qs_tile_clipboard_empty),
                Toast.LENGTH_SHORT,
            ).show()
            finish()
            return
        }

        BackgroundFlutterBridge.executeAction(
            context = applicationContext,
            action = CommandQuickTileService.ACTION_SEND_CLIPBOARD,
            clipboardText = text,
            showToast = true,
        )
        finish()
    }
}
