package br.com.guimaraesdona.companion

import android.app.Activity
import android.app.AlertDialog
import android.content.ComponentName
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.service.quicksettings.TileService

/**
 * Tela leve de preferências do Quick Settings Tile (`ACTION_QS_TILE_PREFERENCES`),
 * permitindo escolher qual ação será executada ao tocar no tile do Command.
 */
class QuickTilePreferencesActivity : Activity() {
    private sealed class TileOption {
        data class Preset(val action: String, val label: String) : TileOption()
        data class DeckButton(
            val profileId: String,
            val buttonId: String,
            val buttonLabel: String,
            val displayLabel: String,
        ) : TileOption()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val tileComponent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent?.getParcelableExtra(Intent.EXTRA_COMPONENT_NAME, ComponentName::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent?.getParcelableExtra<ComponentName>(Intent.EXTRA_COMPONENT_NAME)
        }
        if (tileComponent?.className == SendClipboardTileService::class.java.name) {
            finish()
            return
        }

        val options = mutableListOf<TileOption>(
            TileOption.Preset(
                CommandQuickTileService.ACTION_WAKE_ON_LAN,
                getString(R.string.qs_tile_action_wol),
            ),
            TileOption.Preset(
                CommandQuickTileService.ACTION_CAPTURE_SCREEN,
                getString(R.string.qs_tile_action_capture),
            ),
            TileOption.Preset(
                CommandQuickTileService.ACTION_WORK_MODE,
                getString(R.string.qs_tile_action_work_mode),
            ),
            TileOption.Preset(
                CommandQuickTileService.ACTION_SEND_CLIPBOARD,
                getString(R.string.qs_tile_action_send_clipboard),
            ),
        )

        val catalog = DeckCatalogStore.loadCatalog(applicationContext)
        val multipleProfiles = catalog.profiles.size > 1
        for ((profile, button) in catalog.allButtons()) {
            val displayLabel = if (multipleProfiles) {
                getString(R.string.qs_tile_deck_option_format, button.label, profile.name)
            } else {
                button.label
            }
            options.add(
                TileOption.DeckButton(
                    profileId = profile.id,
                    buttonId = button.id,
                    buttonLabel = button.label,
                    displayLabel = displayLabel,
                ),
            )
        }

        val labels = options.map { option ->
            when (option) {
                is TileOption.Preset -> option.label
                is TileOption.DeckButton -> option.displayLabel
            }
        }.toTypedArray()

        val current = CommandQuickTileService.getConfiguredBinding(applicationContext)
        val checkedIndex = options.indexOfFirst { option ->
            when (option) {
                is TileOption.Preset -> current.action == option.action
                is TileOption.DeckButton ->
                    current.action == CommandQuickTileService.ACTION_DECK_BUTTON &&
                        current.profileId == option.profileId &&
                        current.buttonId == option.buttonId
            }
        }.coerceAtLeast(0)

        AlertDialog.Builder(this)
            .setTitle(R.string.qs_tile_prefs_title)
            .setSingleChoiceItems(labels, checkedIndex) { dialog, which ->
                when (val selected = options.getOrNull(which)) {
                    is TileOption.DeckButton -> {
                        CommandQuickTileService.setConfiguredDeckButton(
                            context = applicationContext,
                            profileId = selected.profileId,
                            buttonId = selected.buttonId,
                            label = selected.buttonLabel,
                        )
                    }
                    is TileOption.Preset -> {
                        CommandQuickTileService.setConfiguredAction(
                            applicationContext,
                            selected.action,
                        )
                    }
                    null -> {
                        CommandQuickTileService.setConfiguredAction(
                            applicationContext,
                            CommandQuickTileService.ACTION_WAKE_ON_LAN,
                        )
                    }
                }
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
