package br.com.guimaraesdona.companion

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.telephony.TelephonyManager

/**
 * BroadcastReceiver declarado no manifesto para acordar o encaminhamento de estado de
 * ligação em segundo plano. Protegido pela flag opt-in e pela permissão `READ_PHONE_STATE`.
 *
 * Lê exclusivamente `TelephonyManager.EXTRA_STATE` — nunca lê `EXTRA_INCOMING_NUMBER`,
 * números de telefone ou contatos.
 */
class CommandPhoneStateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context?, intent: Intent?) {
        val appContext = context?.applicationContext ?: return
        if (intent?.action != TelephonyManager.ACTION_PHONE_STATE_CHANGED) {
            return
        }

        if (!CallAudioConfigStore.isEnabled(appContext) ||
            !CallAudioConfigStore.isPermissionGranted(appContext)
        ) {
            return
        }

        val rawState = intent.getStringExtra(TelephonyManager.EXTRA_STATE) ?: return
        val normalizedState = when (rawState) {
            TelephonyManager.EXTRA_STATE_RINGING -> "ringing"
            TelephonyManager.EXTRA_STATE_OFFHOOK -> "offhook"
            TelephonyManager.EXTRA_STATE_IDLE -> "idle"
            else -> return
        }

        CommandCallStateMonitor.onCallStateChanged(appContext, normalizedState)
    }
}
