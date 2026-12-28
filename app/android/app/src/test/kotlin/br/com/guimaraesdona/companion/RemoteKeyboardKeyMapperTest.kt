package br.com.guimaraesdona.companion

import android.view.KeyEvent
import org.junit.Assert.assertEquals
import org.junit.Test

class RemoteKeyboardKeyMapperTest {
    @Test
    fun parseTextFrameReturnsCommitText() {
        val action = RemoteKeyboardKeyMapper.parseJson("""{"type":"text","text":"Olá mundo"}""")
        assertEquals(RemoteKeyboardKeyMapper.Action.CommitText("Olá mundo"), action)
    }

    @Test
    fun parseBackspaceAndEnterFrames() {
        assertEquals(
            RemoteKeyboardKeyMapper.Action.Backspace,
            RemoteKeyboardKeyMapper.parseJson("""{"type":"backspace"}"""),
        )
        assertEquals(
            RemoteKeyboardKeyMapper.Action.Enter,
            RemoteKeyboardKeyMapper.parseJson("""{"type":"enter"}"""),
        )
    }

    @Test
    fun parseSpecialKeyFrameWithModifiers() {
        val action = RemoteKeyboardKeyMapper.parseJson("""{"type":"key","key":"left","shift":true}""")
        assertEquals(
            RemoteKeyboardKeyMapper.Action.SendKeyCode(KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.META_SHIFT_ON),
            action,
        )
    }

    @Test
    fun parseClipboardContextMenuActions() {
        assertEquals(
            RemoteKeyboardKeyMapper.Action.ContextMenuAction(android.R.id.selectAll),
            RemoteKeyboardKeyMapper.parseJson("""{"type":"key","key":"select_all","ctrl":true}"""),
        )
        assertEquals(
            RemoteKeyboardKeyMapper.Action.ContextMenuAction(android.R.id.paste),
            RemoteKeyboardKeyMapper.parseJson("""{"type":"key","key":"paste","ctrl":true}"""),
        )
    }

    @Test
    fun parseMalformedJsonReturnsIgnored() {
        assertEquals(RemoteKeyboardKeyMapper.Action.Ignored, RemoteKeyboardKeyMapper.parseJson("{bad"))
        assertEquals(RemoteKeyboardKeyMapper.Action.Ignored, RemoteKeyboardKeyMapper.parseJson(""))
    }

    @Test
    fun buildWebSocketUrlConvertsHttpAndHttps() {
        assertEquals(
            "wss://192.168.1.5:4788/api/v1/remote-keyboard/ws",
            RemoteKeyboardWebSocketClient.buildWebSocketUrl("https://192.168.1.5:4788/"),
        )
        assertEquals(
            "ws://192.168.1.5:4787/api/v1/remote-keyboard/ws",
            RemoteKeyboardWebSocketClient.buildWebSocketUrl("http://192.168.1.5:4787"),
        )
    }
}
