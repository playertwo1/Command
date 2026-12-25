package br.com.guimaraesdona.companion

import android.app.Activity
import android.content.ClipboardManager
import android.content.Context
import android.os.Bundle
import android.widget.Toast
import java.util.concurrent.Executors

/**
 * Translucent one-shot activity launched from Quick Settings to satisfy
 * Android 10+ window-focus requirements for reading the system clipboard.
 */
class ClipboardSendActivity : Activity() {
    private var handled = false
    private val ioExecutor = Executors.newSingleThreadExecutor()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || handled) return
        handled = true

        ioExecutor.execute {
            when (val imageRead = ClipboardMediaHelper.readClipboardImage(this)) {
                is ClipboardMediaHelper.ReadImageResult.Success -> {
                    BackgroundFlutterBridge.executeAction(
                        context = applicationContext,
                        action = CommandQuickTileService.ACTION_SEND_CLIPBOARD,
                        clipboardImageBytes = imageRead.bytes,
                        clipboardImageMimeType = imageRead.mimeType,
                        showToast = true,
                    )
                    runOnUiThread { finish() }
                    return@execute
                }
                is ClipboardMediaHelper.ReadImageResult.Error -> {
                    val msgRes = when (imageRead.code) {
                        ClipboardMediaHelper.ERROR_TOO_LARGE -> R.string.qs_tile_clipboard_image_too_large
                        ClipboardMediaHelper.ERROR_UNSUPPORTED_MIME -> R.string.qs_tile_clipboard_image_unsupported
                        else -> R.string.bg_action_failed
                    }
                    runOnUiThread {
                        Toast.makeText(
                            applicationContext,
                            getString(msgRes),
                            Toast.LENGTH_SHORT,
                        ).show()
                        finish()
                    }
                    return@execute
                }
                is ClipboardMediaHelper.ReadImageResult.None -> Unit
            }

            runOnUiThread {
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
                    return@runOnUiThread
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
    }

    override fun onDestroy() {
        ioExecutor.shutdown()
        super.onDestroy()
    }
}
