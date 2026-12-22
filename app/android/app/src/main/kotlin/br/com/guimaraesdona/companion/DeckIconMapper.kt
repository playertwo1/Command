package br.com.guimaraesdona.companion

import androidx.annotation.DrawableRes

/**
 * Mapeia nomes de ícones Material salvos nos botões do Stream Deck para vetores Android
 * usados no widget configurável e no Android Device Controls.
 */
object DeckIconMapper {
    @DrawableRes
    fun resolveDrawable(iconName: String?): Int {
        val normalized = iconName?.trim()?.lowercase().orEmpty()
        return when {
            normalized.contains("mic_off") || normalized.contains("mute_mic") -> R.drawable.ic_deck_mic_off
            normalized.contains("mic") -> R.drawable.ic_deck_mic
            normalized.contains("play") || normalized.contains("pause") || normalized.contains("media") -> R.drawable.ic_deck_play
            normalized.contains("headphone") || normalized.contains("headset") || normalized.contains("audio") -> R.drawable.ic_deck_headphones
            normalized.contains("record") || normalized.contains("radio_button") || normalized.contains("obs") -> R.drawable.ic_deck_record
            normalized.contains("screenshot") || normalized.contains("screen") || normalized.contains("monitor") || normalized.contains("camera") -> R.drawable.ic_deck_screenshot
            normalized.contains("lock") -> R.drawable.ic_deck_lock
            normalized.contains("power") || normalized.contains("shutdown") || normalized.contains("restart") || normalized.contains("wake") -> R.drawable.ic_deck_power
            normalized.contains("volume") || normalized.contains("speaker") || normalized.contains("sound") -> R.drawable.ic_deck_volume
            normalized.contains("grid") || normalized.contains("deck") -> R.drawable.ic_deck_grid
            else -> R.drawable.ic_deck_bolt
        }
    }
}
