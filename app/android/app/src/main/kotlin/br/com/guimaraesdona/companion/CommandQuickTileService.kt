package br.com.guimaraesdona.companion

import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import androidx.annotation.RequiresApi

/**
 * Quick Settings Tile do Command para disparar Wake-on-LAN (ou ação configurada)
 * diretamente pela barra de notificações do Android sem abrir o app.
 */
@RequiresApi(Build.VERSION_CODES.N)
class CommandQuickTileService : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        updateTile(
            state = Tile.STATE_INACTIVE,
            subtitle = getString(R.string.qs_tile_subtitle_idle),
        )
    }

    override fun onClick() {
        super.onClick()
        updateTile(
            state = Tile.STATE_ACTIVE,
            subtitle = getString(R.string.qs_tile_subtitle_running),
        )
        BackgroundFlutterBridge.executeAction(
            context = applicationContext,
            action = "wake_on_lan",
            showToast = true,
        ) { result ->
            updateTile(
                state = Tile.STATE_INACTIVE,
                subtitle = result.message,
            )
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
