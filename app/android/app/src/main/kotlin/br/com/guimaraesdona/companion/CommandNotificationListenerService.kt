package br.com.guimaraesdona.companion

import android.app.Notification
import android.app.NotificationManager
import android.app.RemoteInput
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Bundle
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import java.util.concurrent.ConcurrentHashMap

/**
 * NotificationListenerService opt-in que encaminha apenas notificações de apps
 * explicitamente permitidos pelo usuário para o PC via NativeNotificationForwarder (HTTPS autenticado),
 * além de suportar resposta inline, ações rápidas e sincronização bidirecional de dispensa.
 *
 * Regras de privacidade e ruído:
 * - Desativado por padrão; apps excluídos por padrão.
 * - Ignora o próprio pacote do Command, notificações ongoing/foreground, resumos de grupo e
 *   notificações silenciosas/baixa prioridade.
 * - Não enfileira notificações quando offline e descarta eventos >30s.
 * - Nunca persiste nem grava título/texto/respostas de notificações em disco ou logs.
 */
class CommandNotificationListenerService : NotificationListenerService() {
    companion object {
        private const val MAX_AGE_MS = 30_000L
        private const val MAX_CACHED_ACTIONS = 128
        private const val PC_DISMISS_SUPPRESSION_MS = 5_000L

        @Volatile
        private var activeInstance: CommandNotificationListenerService? = null

        private val activeActions = ConcurrentHashMap<String, List<Notification.Action>>()
        private val recentlyDismissedFromPc = ConcurrentHashMap<String, Long>()

        fun dismissFromPc(notificationKey: String): Boolean {
            val key = notificationKey.trim()
            if (key.isEmpty()) return false
            val service = activeInstance ?: return false
            recentlyDismissedFromPc[key] = System.currentTimeMillis()
            activeActions.remove(key)
            return try {
                service.cancelNotification(key)
                true
            } catch (_: Exception) {
                false
            }
        }

        fun replyFromPc(notificationKey: String, replyText: String): Boolean {
            val key = notificationKey.trim()
            val text = replyText.trim()
            if (key.isEmpty() || text.isEmpty()) return false
            val service = activeInstance ?: return false
            val actions = activeActions[key] ?: return false
            val replyAction = actions.firstOrNull { !it.remoteInputs.isNullOrEmpty() && it.actionIntent != null }
                ?: return false
            val remoteInputs = replyAction.remoteInputs ?: return false
            return try {
                val fillInIntent = Intent()
                val results = Bundle()
                for (ri in remoteInputs) {
                    results.putCharSequence(ri.resultKey, text)
                }
                RemoteInput.addResultsToIntent(remoteInputs, fillInIntent, results)
                replyAction.actionIntent.send(service.applicationContext, 0, fillInIntent)
                true
            } catch (_: Exception) {
                false
            }
        }

        fun triggerActionFromPc(notificationKey: String, actionIndex: Int): Boolean {
            val key = notificationKey.trim()
            if (key.isEmpty() || actionIndex < 0) return false
            val actions = activeActions[key] ?: return false
            if (actionIndex >= actions.size) return false
            val action = actions[actionIndex]
            val intent = action.actionIntent ?: return false
            return try {
                intent.send()
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        activeInstance = this
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?, rankingMap: RankingMap?) {
        activeInstance = this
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

        val rawActions = notification.actions?.toList().orEmpty()
        if (rawActions.isNotEmpty()) {
            if (activeActions.size >= MAX_CACHED_ACTIONS) {
                activeActions.clear()
            }
            activeActions[notificationKey] = rawActions
        } else {
            activeActions.remove(notificationKey)
        }

        var canReply = false
        var replyPlaceholder: String? = null
        val actionPayloads = mutableListOf<MirroredActionPayload>()
        rawActions.forEachIndexed { idx, act ->
            if (actionPayloads.size >= 3) return@forEachIndexed
            val remoteInputs = act.remoteInputs
            val hasRemoteInput = !remoteInputs.isNullOrEmpty()
            val placeholder = if (hasRemoteInput) {
                remoteInputs?.firstOrNull()?.label?.toString()?.trim()?.takeIf { it.isNotEmpty() }
            } else {
                null
            }
            if (hasRemoteInput) {
                canReply = true
                if (replyPlaceholder == null && placeholder != null) {
                    replyPlaceholder = placeholder
                }
            }
            val actTitle = act.title?.toString()?.trim().orEmpty()
            if (actTitle.isNotEmpty() || hasRemoteInput) {
                actionPayloads.add(
                    MirroredActionPayload(
                        index = idx,
                        title = actTitle,
                        hasRemoteInput = hasRemoteInput,
                        replyPlaceholder = placeholder,
                    ),
                )
            }
        }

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
                actions = actionPayloads,
                canReply = canReply,
                replyPlaceholder = replyPlaceholder,
            ),
        )
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification?, rankingMap: RankingMap?, reason: Int) {
        val removed = sbn ?: return
        val key = removed.key?.takeIf { it.isNotBlank() } ?: return
        activeActions.remove(key)

        val pcDismissTs = recentlyDismissedFromPc.remove(key)
        if (pcDismissTs != null && System.currentTimeMillis() - pcDismissTs < PC_DISMISS_SUPPRESSION_MS) {
            return
        }

        val appContext = applicationContext
        if (!NotificationMirrorConfigStore.isEnabled(appContext)) {
            return
        }
        val packageName = removed.packageName?.trim() ?: return
        if (packageName.isEmpty() || packageName == appContext.packageName) {
            return
        }
        if (!NotificationMirrorConfigStore.isPackageAllowed(appContext, packageName)) {
            return
        }
        if (!isNetworkAvailable(appContext)) {
            return
        }

        NativeNotificationForwarder.forwardDismiss(appContext, key)
    }

    override fun onListenerDisconnected() {
        // Degradação graciosa se o usuário revogar acesso às notificações: fecha pool HTTP e limpa cache em memória.
        if (activeInstance === this) {
            activeInstance = null
        }
        activeActions.clear()
        recentlyDismissedFromPc.clear()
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
