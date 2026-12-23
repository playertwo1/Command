package br.com.guimaraesdona.companion

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import androidx.annotation.RequiresApi

/**
 * Quick Settings Tile do Command para disparar Wake-on-LAN, captura de tela ou Modo Trabalho
 * diretamente pela barra de notificações do Android sem abrir o app.
 */
@RequiresApi(Build.VERSION_CODES.N)
class CommandQuickTileService : TileService() {
    companion object {
        const val PREFS_NAME = "FlutterSharedPreferences"
        const val KEY_TILE_ACTION = "flutter.qs_tile_action"
        const val KEY_TILE_DECK_PROFILE_ID = "flutter.qs_tile_deck_profile_id"
        const val KEY_TILE_DECK_BUTTON_ID = "flutter.qs_tile_deck_button_id"
        const val KEY_TILE_DECK_LABEL = "flutter.qs_tile_deck_label"

        const val ACTION_WAKE_ON_LAN = "wake_on_lan"
        const val ACTION_CAPTURE_SCREEN = "capture_screen"
        const val ACTION_WORK_MODE = "work_mode"
        const val ACTION_SEND_CLIPBOARD = "send_clipboard"
        const val ACTION_DECK_BUTTON = "deck_button"

        const val WOL_SETUP_URI = "command://shortcut/wol_setup"
        const val ERROR_WOL_NOT_CONFIGURED = "wol_not_configured"

        val supportedActions = listOf(
            ACTION_WAKE_ON_LAN,
            ACTION_CAPTURE_SCREEN,
            ACTION_WORK_MODE,
            ACTION_SEND_CLIPBOARD,
            ACTION_DECK_BUTTON,
        )

        data class TileBinding(
            val action: String,
            val profileId: String? = null,
            val buttonId: String? = null,
            val label: String? = null,
        )

        fun getConfiguredBinding(context: Context): TileBinding {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val saved = prefs.getString(KEY_TILE_ACTION, ACTION_WAKE_ON_LAN)?.trim()?.lowercase()
            if (saved == ACTION_DECK_BUTTON) {
                val profileId = prefs.getString(KEY_TILE_DECK_PROFILE_ID, null)?.trim()
                val buttonId = prefs.getString(KEY_TILE_DECK_BUTTON_ID, null)?.trim()
                val label = prefs.getString(KEY_TILE_DECK_LABEL, null)?.trim()
                if (!profileId.isNullOrEmpty() && !buttonId.isNullOrEmpty()) {
                    return TileBinding(
                        action = ACTION_DECK_BUTTON,
                        profileId = profileId,
                        buttonId = buttonId,
                        label = label,
                    )
                }
            }
            val validAction = if (saved in supportedActions && saved != ACTION_DECK_BUTTON) {
                saved!!
            } else {
                ACTION_WAKE_ON_LAN
            }
            return TileBinding(action = validAction)
        }

        fun getConfiguredAction(context: Context): String = getConfiguredBinding(context).action

        fun setConfiguredAction(context: Context, action: String) {
            val normalized = action.trim().lowercase()
            val valid = if (normalized in supportedActions && normalized != ACTION_DECK_BUTTON) {
                normalized
            } else {
                ACTION_WAKE_ON_LAN
            }
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_TILE_ACTION, valid)
                .remove(KEY_TILE_DECK_PROFILE_ID)
                .remove(KEY_TILE_DECK_BUTTON_ID)
                .remove(KEY_TILE_DECK_LABEL)
                .apply()
        }

        fun setConfiguredDeckButton(
            context: Context,
            profileId: String,
            buttonId: String,
            label: String,
        ) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_TILE_ACTION, ACTION_DECK_BUTTON)
                .putString(KEY_TILE_DECK_PROFILE_ID, profileId.trim())
                .putString(KEY_TILE_DECK_BUTTON_ID, buttonId.trim())
                .putString(KEY_TILE_DECK_LABEL, label.trim())
                .apply()
        }

        fun subtitleForAction(context: Context, action: String): String = when (action) {
            ACTION_CAPTURE_SCREEN -> context.getString(R.string.qs_tile_action_capture)
            ACTION_WORK_MODE -> context.getString(R.string.qs_tile_action_work_mode)
            ACTION_SEND_CLIPBOARD -> context.getString(R.string.qs_tile_action_send_clipboard)
            else -> context.getString(R.string.qs_tile_action_wol)
        }

        fun subtitleForBinding(context: Context, binding: TileBinding): String {
            if (binding.action != ACTION_DECK_BUTTON) {
                return subtitleForAction(context, binding.action)
            }
            val catalog = DeckCatalogStore.loadCatalog(context)
            val match = catalog.findButton(binding.profileId, binding.buttonId)
            return match?.second?.label
                ?: binding.label?.takeIf { it.isNotBlank() }
                ?: context.getString(R.string.deck_widget_title)
        }
    }

    override fun onStartListening() {
        super.onStartListening()
        val binding = getConfiguredBinding(applicationContext)
        updateTile(
            state = Tile.STATE_INACTIVE,
            subtitle = subtitleForBinding(this, binding),
        )
    }

    override fun onClick() {
        super.onClick()
        val binding = getConfiguredBinding(applicationContext)
        if (binding.action == ACTION_SEND_CLIPBOARD) {
            val launchAction = Runnable { launchClipboardActivityAndCollapse() }
            if (isLocked) {
                unlockAndRun(launchAction)
            } else {
                launchAction.run()
            }
            return
        }
        updateTile(
            state = Tile.STATE_ACTIVE,
            subtitle = getString(R.string.qs_tile_subtitle_running),
        )
        BackgroundFlutterBridge.executeAction(
            context = applicationContext,
            action = binding.action,
            profileId = binding.profileId,
            buttonId = binding.buttonId,
            showToast = false,
        ) { result ->
            updateTile(
                state = Tile.STATE_INACTIVE,
                subtitle = result.message,
            )
            val needsWolSetup = !result.ok && (
                result.launchUri == WOL_SETUP_URI ||
                    result.errorCode == ERROR_WOL_NOT_CONFIGURED
            )
            if (needsWolSetup) {
                launchUriAndCollapse(WOL_SETUP_URI)
            } else if (result.requiresForeground && !result.launchUri.isNullOrBlank()) {
                launchUriAndCollapse(result.launchUri)
            }
        }
    }

    private fun launchClipboardActivityAndCollapse() {
        val intent = Intent(this, ClipboardSendActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_NO_HISTORY or
                Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val pendingIntent = PendingIntent.getActivity(
                this,
                203,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            startActivityAndCollapse(pendingIntent)
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(intent)
        }
    }

    private fun launchUriAndCollapse(rawUri: String) {
        val intent = Intent(this, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            data = Uri.parse(rawUri)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val pendingIntent = PendingIntent.getActivity(
                this,
                201,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            startActivityAndCollapse(pendingIntent)
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(intent)
        }
    }

    private fun updateTile(state: Int, subtitle: String) {
        val tile = qsTile ?: return
        tile.state = state
        tile.label = getString(R.string.qs_tile_label)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.subtitle = subtitle
        }
        tile.updateTile()
    }
}
