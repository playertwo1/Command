package br.com.guimaraesdona.companion

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import android.content.res.Resources
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CommandQuickTileServiceTest {

    private class InMemorySharedPreferences : SharedPreferences {
        private val data = mutableMapOf<String, Any?>()

        override fun getAll(): MutableMap<String, *> = HashMap(data)

        override fun getString(key: String?, defValue: String?): String? =
            (data[key] as? String) ?: defValue

        @Suppress("UNCHECKED_CAST")
        override fun getStringSet(key: String?, defValues: MutableSet<String>?): MutableSet<String>? =
            (data[key] as? MutableSet<String>) ?: defValues

        override fun getInt(key: String?, defValue: Int): Int =
            (data[key] as? Int) ?: defValue

        override fun getLong(key: String?, defValue: Long): Long =
            (data[key] as? Long) ?: defValue

        override fun getFloat(key: String?, defValue: Float): Float =
            (data[key] as? Float) ?: defValue

        override fun getBoolean(key: String?, defValue: Boolean): Boolean =
            (data[key] as? Boolean) ?: defValue

        override fun contains(key: String?): Boolean = data.containsKey(key)

        override fun edit(): SharedPreferences.Editor = object : SharedPreferences.Editor {
            private val staged = mutableMapOf<String, Any?>()
            private val removed = mutableSetOf<String>()
            private var clearAll = false

            override fun putString(key: String?, value: String?): SharedPreferences.Editor {
                if (key != null) {
                    removed.remove(key)
                    staged[key] = value
                }
                return this
            }

            override fun putStringSet(key: String?, values: MutableSet<String>?): SharedPreferences.Editor {
                if (key != null) {
                    removed.remove(key)
                    staged[key] = values
                }
                return this
            }

            override fun putInt(key: String?, value: Int): SharedPreferences.Editor {
                if (key != null) {
                    removed.remove(key)
                    staged[key] = value
                }
                return this
            }

            override fun putLong(key: String?, value: Long): SharedPreferences.Editor {
                if (key != null) {
                    removed.remove(key)
                    staged[key] = value
                }
                return this
            }

            override fun putFloat(key: String?, value: Float): SharedPreferences.Editor {
                if (key != null) {
                    removed.remove(key)
                    staged[key] = value
                }
                return this
            }

            override fun putBoolean(key: String?, value: Boolean): SharedPreferences.Editor {
                if (key != null) {
                    removed.remove(key)
                    staged[key] = value
                }
                return this
            }

            override fun remove(key: String?): SharedPreferences.Editor {
                if (key != null) {
                    staged.remove(key)
                    removed.add(key)
                }
                return this
            }

            override fun clear(): SharedPreferences.Editor {
                clearAll = true
                staged.clear()
                removed.clear()
                return this
            }

            override fun commit(): Boolean {
                apply()
                return true
            }

            override fun apply() {
                if (clearAll) {
                    data.clear()
                }
                for (key in removed) {
                    data.remove(key)
                }
                data.putAll(staged)
            }
        }

        override fun registerOnSharedPreferenceChangeListener(
            listener: SharedPreferences.OnSharedPreferenceChangeListener?,
        ) {}

        override fun unregisterOnSharedPreferenceChangeListener(
            listener: SharedPreferences.OnSharedPreferenceChangeListener?,
        ) {}
    }

    @Suppress("DEPRECATION")
    private class FakeTileResources : Resources(null, null, null) {
        override fun getString(id: Int): String = when (id) {
            R.string.qs_tile_action_send_clipboard -> "Send Clipboard"
            R.string.qs_tile_action_capture -> "Take Screenshot"
            R.string.qs_tile_action_work_mode -> "Work Mode"
            R.string.qs_tile_action_wol -> "Wake-on-LAN"
            else -> "res:$id"
        }
    }

    private class FakeTileContext : ContextWrapper(null) {
        private val prefs = InMemorySharedPreferences()
        private val fakeResources = FakeTileResources()

        override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences = prefs

        override fun getResources(): Resources = fakeResources
    }

    @Test
    fun supportedActionsIncludesSendClipboard() {
        assertTrue(
            CommandQuickTileService.supportedActions.contains(
                CommandQuickTileService.ACTION_SEND_CLIPBOARD,
            ),
        )
    }

    @Test
    fun setAndGetConfiguredActionPersistsSendClipboard() {
        val context: Context = FakeTileContext()

        CommandQuickTileService.setConfiguredAction(
            context,
            CommandQuickTileService.ACTION_SEND_CLIPBOARD,
        )

        assertEquals(
            CommandQuickTileService.ACTION_SEND_CLIPBOARD,
            CommandQuickTileService.getConfiguredAction(context),
        )
        assertEquals(
            CommandQuickTileService.ACTION_SEND_CLIPBOARD,
            CommandQuickTileService.getConfiguredBinding(context).action,
        )
    }

    @Test
    fun subtitleForActionReturnsSendClipboardLabel() {
        val context: Context = FakeTileContext()

        assertEquals(
            "Send Clipboard",
            CommandQuickTileService.subtitleForAction(
                context,
                CommandQuickTileService.ACTION_SEND_CLIPBOARD,
            ),
        )
    }
}
