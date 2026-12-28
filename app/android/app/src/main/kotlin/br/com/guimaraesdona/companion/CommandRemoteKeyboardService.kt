package br.com.guimaraesdona.companion

import android.content.Context
import android.graphics.Color
import android.inputmethodservice.InputMethodService
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/**
 * Native Android InputMethodService that receives keystrokes typed on the paired PC
 * and commits them into the currently focused Android text field.
 */
class CommandRemoteKeyboardService : InputMethodService() {
    private var wsClient: RemoteKeyboardWebSocketClient? = null
    private var statusView: TextView? = null

    override fun onCreateInputView(): View {
        val density = resources.displayMetrics.density
        val padH = (16 * density).toInt()
        val padV = (12 * density).toInt()

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(Color.parseColor("#181A20"))
            setPadding(padH, padV, padH, padV)
        }

        val label = TextView(this).apply {
            text = getString(R.string.command_ime_status_connecting)
            setTextColor(Color.WHITE)
            textSize = 14f
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        }
        statusView = label

        val switchBtn = Button(this).apply {
            text = getString(R.string.command_ime_switch_keyboard)
            isAllCaps = false
            setOnClickListener {
                val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
                imm?.showInputMethodPicker()
            }
        }

        root.addView(label)
        root.addView(switchBtn)
        return root
    }

    override fun onStartInputView(info: EditorInfo?, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        if (wsClient == null) {
            wsClient = RemoteKeyboardWebSocketClient(
                targetStore = AndroidMirrorTargetStore(this),
                onEvent = ::applyAction,
                onStateChanged = ::updateStatus,
            )
        }
        wsClient?.start()
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        wsClient?.stop()
        super.onFinishInputView(finishingInput)
    }

    override fun onDestroy() {
        wsClient?.stop()
        wsClient = null
        super.onDestroy()
    }

    private fun updateStatus(state: RemoteKeyboardWebSocketClient.State) {
        val textRes = when (state) {
            RemoteKeyboardWebSocketClient.State.CONNECTED -> R.string.command_ime_status_connected
            RemoteKeyboardWebSocketClient.State.CONNECTING -> R.string.command_ime_status_connecting
            RemoteKeyboardWebSocketClient.State.UNCONFIGURED -> R.string.command_ime_status_unconfigured
        }
        statusView?.setText(textRes)
    }

    private fun applyAction(action: RemoteKeyboardKeyMapper.Action) {
        val ic = currentInputConnection ?: return
        when (action) {
            is RemoteKeyboardKeyMapper.Action.CommitText -> {
                ic.commitText(action.text, 1)
            }
            RemoteKeyboardKeyMapper.Action.Backspace -> {
                val selected = ic.getSelectedText(0)
                if (!selected.isNullOrEmpty()) {
                    ic.commitText("", 1)
                } else {
                    ic.deleteSurroundingText(1, 0)
                }
            }
            RemoteKeyboardKeyMapper.Action.Enter -> {
                val editorInfo = currentInputEditorInfo
                val imeAction = editorInfo?.imeOptions?.and(EditorInfo.IME_MASK_ACTION) ?: EditorInfo.IME_ACTION_NONE
                val isMultiline = (editorInfo?.inputType ?: 0) and android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE != 0
                if (!isMultiline && imeAction != EditorInfo.IME_ACTION_NONE && imeAction != EditorInfo.IME_ACTION_UNSPECIFIED) {
                    ic.performEditorAction(imeAction)
                } else {
                    ic.commitText("\n", 1)
                }
            }
            is RemoteKeyboardKeyMapper.Action.SendKeyCode -> {
                ic.sendKeyEvent(KeyEvent(0, 0, KeyEvent.ACTION_DOWN, action.keyCode, 0, action.metaState))
                ic.sendKeyEvent(KeyEvent(0, 0, KeyEvent.ACTION_UP, action.keyCode, 0, action.metaState))
            }
            is RemoteKeyboardKeyMapper.Action.ContextMenuAction -> {
                ic.performContextMenuAction(action.id)
            }
            RemoteKeyboardKeyMapper.Action.Ignored -> Unit
        }
    }
}
