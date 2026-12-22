package br.com.guimaraesdona.companion

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * NotificationListenerService opt-in que encaminha apenas notificações de apps
 * explicitamente permitidos pelo usuário para o PC via NativeNotificationForwarder (HTTPS autenticado).
 *
 * Regras de privacidade e ruído:
 * - Desativado por padrão; apps excluídos por padrão.
 * - Ignora o próprio pacote do Command, notificações ongoing/foreground, resumos de grupo e
 *   notificações silenciosas/baixa prioridade.
 * - Não enfileira notificações quando offline e descarta eventos >30s.
 * - Nunca persiste nem grava título/texto de notificações em disco ou logs.
 */
class CommandNotificationListenerService : NotificationListenerService() {
    companion object {
        private const val MAX_AGE_MS = 30_000L
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?, rankingMap: RankingMap?) {
        val activeSbn = sbn ?: return
        val appContext = applicationContext

        // Opt-in estrito: sai imediatamente se desativado ou pacote não estiver na allowlist.
        if (!NotificationMirrorConfigStore.isEnabled(appContext)) {
            return
        }

        val packageName = activeSbn.packageName?.trim() ?: return
        if (packageName.isEmpty() || packageName == appContext.packageName) {
            return
        }

        if (!NotificationMirrorConfigStore.isPackageAllowed(appContext, packageName)) {
            return
        }

        val notification = activeSbn.notification ?: return
        if (shouldExcludeNotification(activeSbn, notification, rankingMap)) {
            return
        }

        val postTimeMs = activeSbn.postTime.takeIf { it > 0L } ?: System.currentTimeMillis()
        if (System.currentTimeMillis() - postTimeMs > MAX_AGE_MS) {
            return
        }

        // Sem rede ativa: descarta sem enfileirar alertas antigos.
        if (!isNetworkAvailable(appContext)) {
            return
        }

        val extras = notification.extras
        val title = extras?.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim().orEmpty()
        val bigText = extras?.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()?.trim().orEmpty()
        val regularText = extras?.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim().orEmpty()
        val body = if (bigText.isNotEmpty()) bigText else regularText

        if (title.isEmpty() && body.isEmpty()) {
            return
        }

        val notificationKey = activeSbn.key?.takeIf { it.isNotBlank() }
            ?: "$packageName|${activeSbn.id}|$postTimeMs"
        val appLabel = NotificationMirrorConfigStore.getAppLabel(appContext, packageName)

        NativeNotificationForwarder.forwardNotification(
            appContext,
            RawMirroredNotification(
                notificationKey = notificationKey,
                packageName = packageName,
                appLabel = appLabel,
                title = title,
                text = body,
                postTimeMs = postTimeMs,
                ownPackageName = appContext.packageName,
            ),
        )
    }

    override fun onListenerDisconnected() {
        // Degradação graciosa se o usuário revogar acesso às notificações: fecha pool HTTP e limpa cache em memória.
        NativeNotificationForwarder.resetConnectionAndCache()
        super.onListenerDisconnected()
    }

    private fun shouldExcludeNotification(
        sbn: StatusBarNotification,
        notification: Notification,
        rankingMap: RankingMap?,
    ): Boolean {
        val flags = notification.flags
        if (sbn.isOngoing ||
            (flags and Notification.FLAG_ONGOING_EVENT) != 0 ||
            (flags and Notification.FLAG_FOREGROUND_SERVICE) != 0 ||
            (flags and Notification.FLAG_GROUP_SUMMARY) != 0
        ) {
            return true
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ranking = Ranking()
            if (rankingMap != null && rankingMap.getRanking(sbn.key, ranking)) {
                if (ranking.importance <= NotificationManager.IMPORTANCE_LOW || ranking.isAmbient) {
                    return true
                }
            }
        } else {
            @Suppress("DEPRECATION")
            if (notification.priority < Notification.PRIORITY_DEFAULT) {
                return true
            }
        }

        return false
    }

    private fun isNetworkAvailable(context: Context): Boolean {
        return try {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val network = cm.activeNetwork ?: return false
                val caps = cm.getNetworkCapabilities(network) ?: return false
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) ||
                    caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            } else {
                @Suppress("DEPRECATION")
                cm.activeNetworkInfo?.isConnected == true
            }
        } catch (_: Exception) {
            false
        }
    }
}
