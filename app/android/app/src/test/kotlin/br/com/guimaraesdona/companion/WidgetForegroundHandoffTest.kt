package br.com.guimaraesdona.companion

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WidgetForegroundHandoffTest {

    @Test
    fun isCommandSchemeUriMatchesCaseInsensitively() {
        assertTrue(WidgetForegroundHandoff.isCommandSchemeUri("command://shortcut/work_mode"))
        assertTrue(WidgetForegroundHandoff.isCommandSchemeUri("COMMAND://shortcut/deck_button"))
        assertTrue(WidgetForegroundHandoff.isCommandSchemeUri("CoMmAnD://shortcut/work_mode?routineId=r1"))
        assertFalse(WidgetForegroundHandoff.isCommandSchemeUri("https://example.com"))
        assertFalse(WidgetForegroundHandoff.isCommandSchemeUri("http://command.local"))
        assertFalse(WidgetForegroundHandoff.isCommandSchemeUri("command"))
        assertFalse(WidgetForegroundHandoff.isCommandSchemeUri("://shortcut/work_mode"))
        assertFalse(WidgetForegroundHandoff.isCommandSchemeUri(""))
    }

    @Test
    fun resolveForegroundUriReturnsTrimmedCommandUriWithoutEvaluatingFallback() {
        var fallbackEvaluated = false

        val resolved = WidgetForegroundHandoff.resolveForegroundUri(
            launchUri = "  COMMAND://shortcut/work_mode?routineId=abc  ",
            fallbackUri = {
                fallbackEvaluated = true
                "command://shortcut/fallback"
            },
            uriParser = { it },
        )

        assertEquals("COMMAND://shortcut/work_mode?routineId=abc", resolved)
        assertFalse("Fallback URI must be lazy and skipped for valid command:// URIs", fallbackEvaluated)
    }

    @Test
    fun resolveForegroundUriFallsBackForNullBlankAndNonCommandUris() {
        val cases = listOf(
            null,
            "",
            "   ",
            "https://evil.example/phish",
            "file:///etc/passwd",
            "/shortcut/work_mode",
        )

        for (launchUri in cases) {
            var fallbackCalls = 0
            val resolved = WidgetForegroundHandoff.resolveForegroundUri(
                launchUri = launchUri,
                fallbackUri = {
                    fallbackCalls++
                    "command://shortcut/deck_button"
                },
                uriParser = { it },
            )

            assertEquals("Expected fallback for launchUri=$launchUri", "command://shortcut/deck_button", resolved)
            assertEquals("Fallback should be invoked once for launchUri=$launchUri", 1, fallbackCalls)
        }
    }

    @Test
    fun resolveNotificationBodyUsesFallbackWhenMessageIsBlank() {
        assertEquals(
            "Widget ready",
            WidgetForegroundHandoff.resolveNotificationBody("") { "Widget ready" },
        )
        assertEquals(
            "Deck ready",
            WidgetForegroundHandoff.resolveNotificationBody("   \t\n ") { "Deck ready" },
        )

        var fallbackEvaluated = false
        val resolved = WidgetForegroundHandoff.resolveNotificationBody("Confirm routine in app") {
            fallbackEvaluated = true
            "Widget ready"
        }
        assertEquals("Confirm routine in app", resolved)
        assertFalse("Fallback body must not be evaluated when message is non-blank", fallbackEvaluated)
    }
}
