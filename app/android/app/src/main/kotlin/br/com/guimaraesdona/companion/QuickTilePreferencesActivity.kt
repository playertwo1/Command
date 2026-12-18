package br.com.guimaraesdona.companion

import android.app.Activity
import android.app.AlertDialog
import android.content.ComponentName
import android.os.Build
import android.os.Bundle
import android.service.quicksettings.TileService

/**
 * Tela leve de preferências do Quick Settings Tile (`ACTION_QS_TILE_PREFERENCES`),
 * permitindo escolher qual ação será executada ao tocar no tile do Command.
 */
class QuickTilePreferencesActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val actions = arrayOf(
            CommandQuickTileService.ACTION_WAKE_ON_LAN,
            CommandQuickTileService.ACTION_CAPTURE_SCREEN,
            CommandQuickTileService.ACTION_WORK_MODE,
        )
        val labels = arrayOf(
            getString(R.string.qs_tile_action_wol),
            getString(R.string.qs_tile_action_capture),
            getString(R.string.qs_tile_action_work_mode),
        )
        val current = CommandQuickTileService.getConfiguredAction(applicationContext)
        val checkedIndex = actions.indexOf(current).coerceAtLeast(0)

        AlertDialog.Builder(this)
            .setTitle(R.string.qs_tile_prefs_title)
            .setSingleChoiceItems(labels, checkedIndex) { dialog, which ->
                val selected = actions.getOrElse(which) {
                    CommandQuickTileService.ACTION_WAKE_ON_LAN
                }
                CommandQuickTileService.setConfiguredAction(applicationContext, selected)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    TileService.requestListeningState(
                        applicationContext,
                        ComponentName(applicationContext, CommandQuickTileService::class.java),
                    )
                }
                dialog.dismiss()
                finish()
            }
            .setNegativeButton(R.string.qs_tile_prefs_cancel) { dialog, _ ->
                dialog.dismiss()
                finish()
            }
            .setOnCancelListener { finish() }
            .show()
    }
}
