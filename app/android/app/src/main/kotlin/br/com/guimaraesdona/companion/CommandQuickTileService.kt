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

        const val ACTION_WAKE_ON_LAN = "wake_on_lan"
        const val ACTION_CAPTURE_SCREEN = "capture_screen"
        const val ACTION_WORK_MODE = "work_mode"

        const val WOL_SETUP_URI = "command://shortcut/wol_setup"
        const val ERROR_WOL_NOT_CONFIGURED = "wol_not_configured"

        val supportedActions = listOf(
            ACTION_WAKE_ON_LAN,
            ACTION_CAPTURE_SCREEN,
            ACTION_WORK_MODE,
        )

        fun getConfiguredAction(context: Context): String {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val saved = prefs.getString(KEY_TILE_ACTION, ACTION_WAKE_ON_LAN)?.trim()?.lowercase()
            return if (saved in supportedActions) saved!! else ACTION_WAKE_ON_LAN
        }

        fun setConfiguredAction(context: Context, action: String) {
            val normalized = action.trim().lowercase()
            val valid = if (normalized in supportedActions) normalized else ACTION_WAKE_ON_LAN
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_TILE_ACTION, valid)
                .apply()
        }

        fun subtitleForAction(context: Context, action: String): String = when (action) {
            ACTION_CAPTURE_SCREEN -> context.getString(R.string.qs_tile_action_capture)
            ACTION_WORK_MODE -> context.getString(R.string.qs_tile_action_work_mode)
            else -> context.getString(R.string.qs_tile_action_wol)
        }
    }

    override fun onStartListening() {
        super.onStartListening()
        val configuredAction = getConfiguredAction(applicationContext)
        updateTile(
            state = Tile.STATE_INACTIVE,
            subtitle = subtitleForAction(this, configuredAction),
        )
    }

    override fun onClick() {
        super.onClick()
        val configuredAction = getConfiguredAction(applicationContext)
        updateTile(
            state = Tile.STATE_ACTIVE,
            subtitle = getString(R.string.qs_tile_subtitle_running),
        )
        BackgroundFlutterBridge.executeAction(
            context = applicationContext,
            action = configuredAction,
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
                launchWolSetup()
            }
        }
    }

    private fun launchWolSetup() {
        val intent = Intent(this, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            data = Uri.parse(WOL_SETUP_URI)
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
