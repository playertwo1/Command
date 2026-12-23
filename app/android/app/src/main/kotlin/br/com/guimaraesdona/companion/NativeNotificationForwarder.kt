package br.com.guimaraesdona.companion

import android.content.Context
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.ThreadFactory

/**
 * Dados brutos de uma notificação elegível capturada pelo `CommandNotificationListenerService`.
 * Nunca deve ser persistido ou logado em disco/logcat.
 */
data class RawMirroredNotification(
    val notificationKey: String,
    val packageName: String,
    val appLabel: String,
    val title: String,
    val text: String,
    val postTimeMs: Long,
    val ownPackageName: String = NotificationMirrorPayloadSanitizer.COMMAND_PACKAGE_NAME,
    val actions: List<MirroredActionPayload> = emptyList(),
    val canReply: Boolean = false,
    val replyPlaceholder: String? = null,
)

/**
 * Worker nativo de encaminhamento de notificações com:
 * - Executor single-thread dedicado (zero bloqueio na main thread e zero `FlutterEngine`);
 * - Fila limitada a 5 notificações pendentes e descarte silencioso >30s;
 * - Cache em memória da configuração/credencial do PC ativo;
 * - Cliente OkHttp persistente com pool keep-alive e certificate pinning SHA-256 DER.
 */
class NotificationForwarderWorker(
    private val targetStore: MirrorTargetStore,
    private val clockMs: () -> Long = { System.currentTimeMillis() },
    private val clientFactory: (MirrorTargetConfig) -> OkHttpClient = PinnedTlsHttpClientFactory::createClient,
    private val clientCloser: (OkHttpClient?) -> Unit = PinnedTlsHttpClientFactory::closeClient,
    private val executor: ExecutorService = Executors.newSingleThreadExecutor(NamedDaemonThreadFactory()),
) {
    companion object {
        const val MAX_PENDING_NOTIFICATIONS = 5
        const val MAX_NOTIFICATION_AGE_MS = NotificationMirrorPayloadSanitizer.MAX_NOTIFICATION_AGE_MS
        const val MIRROR_ENDPOINT_PATH = "/api/v1/notifications/mirror"
        const val DISMISS_ENDPOINT_PATH = "/api/v1/notifications/dismiss"
        private val JSON_MEDIA_TYPE = "application/json; charset=utf-8".toMediaType()
    }

    private val queueLock = Any()
    private val pendingQueue = ArrayDeque<RawMirroredNotification>()
    private var drainScheduled = false

    private val stateLock = Any()
    private var targetLoaded = false
    private var cachedTarget: MirrorTargetConfig? = null
    private var activeClient: OkHttpClient? = null
    private var activeClientTarget: MirrorTargetConfig? = null

    /**
     * Enfileira uma notificação para envio em background.
     * Retorna `true` se enfileirada, ou `false` se descartada por idade (>30s) ou fila cheia (>=5).
     */
    fun enqueue(notification: RawMirroredNotification): Boolean {
        if (clockMs() - notification.postTimeMs > MAX_NOTIFICATION_AGE_MS) {
            return false
        }
        val shouldSchedule: Boolean
        synchronized(queueLock) {
            if (pendingQueue.size >= MAX_PENDING_NOTIFICATIONS) {
                return false
            }
            pendingQueue.addLast(notification)
            shouldSchedule = !drainScheduled
            if (shouldSchedule) {
                drainScheduled = true
            }
        }
        if (shouldSchedule) {
            try {
                executor.execute(::drainLoop)
            } catch (_: Exception) {
                synchronized(queueLock) {
                    drainScheduled = false
                }
                return false
            }
        }
        return true
    }

    fun enqueueDismiss(notificationKey: String) {
        val cleanKey = notificationKey.trim()
        if (cleanKey.isEmpty()) return
        try {
            executor.execute {
                sendDismiss(cleanKey)
            }
        } catch (_: Exception) {
            // Executor already shut down
        }
    }

    /**
     * Atualiza o alvo ativo no armazenamento seguro, invalida o cache em memória
     * e fecha o pool de conexões HTTP anterior.
     */
    fun updateTarget(target: MirrorTargetConfig) {
        targetStore.save(target)
        val oldClient: OkHttpClient?
        synchronized(stateLock) {
            cachedTarget = target
            targetLoaded = true
            oldClient = if (activeClientTarget != target) {
                val prev = activeClient
                activeClient = null
                activeClientTarget = null
                prev
            } else {
                null
            }
        }
        clientCloser(oldClient)
    }

    /**
     * Remove o alvo ativo do armazenamento seguro, limpa o cache de credenciais em memória,
     * descarta itens pendentes e fecha o pool de conexões HTTP.
     */
    fun clearTarget() {
        targetStore.clear()
        resetConnectionAndCache()
    }

    /**
     * Limpa o cache de credenciais em memória, descarta fila pendente e fecha o pool HTTP.
     * Usado quando o espelhamento é desativado ou `onListenerDisconnected` é chamado.
     */
    fun resetConnectionAndCache() {
        synchronized(queueLock) {
            pendingQueue.clear()
        }
        val oldClient: OkHttpClient?
        synchronized(stateLock) {
            cachedTarget = null
            targetLoaded = false
            oldClient = activeClient
            activeClient = null
            activeClientTarget = null
        }
        clientCloser(oldClient)
    }

    /**
     * Encerra recursos (usado principalmente em testes).
     */
    fun shutdown() {
        resetConnectionAndCache()
        executor.shutdown()
    }

    internal fun hasCachedTargetForTesting(): Boolean = synchronized(stateLock) {
        targetLoaded && cachedTarget != null
    }

    internal fun hasActiveClientForTesting(): Boolean = synchronized(stateLock) {
        activeClient != null
    }

    private fun drainLoop() {
        while (true) {
            val next = synchronized(queueLock) {
                val item = pendingQueue.removeFirstOrNull()
                if (item == null) {
                    drainScheduled = false
                    return
                }
                item
            }
            try {
                processSingle(next)
            } catch (_: Exception) {
                // Descarta silenciosamente em caso de falha inesperada; nunca exibe Toast ou loga corpo.
            }
        }
    }

    private fun processSingle(notification: RawMirroredNotification) {
        val now = clockMs()
        val basePrepared = NotificationMirrorPayloadSanitizer.prepare(
            notificationKey = notification.notificationKey,
            packageName = notification.packageName,
            appLabel = notification.appLabel,
            title = notification.title,
            text = notification.text,
            postTimeMs = notification.postTimeMs,
            nowMs = now,
            ownPackageName = notification.ownPackageName,
        ) ?: return

        val safeActions = notification.actions.take(3).map { act ->
            MirroredActionPayload(
                index = act.index,
                title = NotificationMirrorPayloadSanitizer.truncate(
                    NotificationMirrorPayloadSanitizer.sanitizeNotificationText(act.title.trim()),
                    40,
                ),
                hasRemoteInput = act.hasRemoteInput,
                replyPlaceholder = act.replyPlaceholder?.trim()?.takeIf { it.isNotEmpty() }?.let {
                    NotificationMirrorPayloadSanitizer.truncate(
                        NotificationMirrorPayloadSanitizer.sanitizeNotificationText(it),
                        NotificationMirrorPayloadSanitizer.MAX_APP_LABEL_LENGTH,
                    )
                },
            )
        }
        val safePlaceholder = notification.replyPlaceholder?.trim()?.takeIf { it.isNotEmpty() }?.let {
            NotificationMirrorPayloadSanitizer.truncate(
                NotificationMirrorPayloadSanitizer.sanitizeNotificationText(it),
                NotificationMirrorPayloadSanitizer.MAX_APP_LABEL_LENGTH,
            )
        }
        val prepared = basePrepared.copy(
            actions = safeActions,
            canReply = notification.canReply || safeActions.any { it.hasRemoteInput },
            replyPlaceholder = safePlaceholder,
        )

        val (target, client) = getOrCreateTargetAndClient() ?: return
        val baseUrl = target.normalizedBaseUrl
        if (baseUrl.isEmpty()) return

        val requestBuilder = Request.Builder()
            .url(baseUrl + MIRROR_ENDPOINT_PATH)
            .header("Accept-Language", target.normalizedAcceptLanguage)
            .post(prepared.toJson().toRequestBody(JSON_MEDIA_TYPE))

        if (target.hasPinnedControl) {
            requestBuilder.header("Authorization", "Bearer ${target.normalizedCredential}")
        } else {
            val apiKey = target.normalizedApiKey
            if (apiKey != null) {
                requestBuilder.header("X-API-KEY", apiKey)
            }
        }

        try {
            client.newCall(requestBuilder.build()).execute().use { response ->
                // Drena/fecha o corpo para devolver o socket keep-alive ao ConnectionPool.
                response.body?.byteStream()?.use { stream ->
                    val buffer = ByteArray(1024)
                    while (stream.read(buffer) != -1) {
                        // discard
                    }
                }
            }
        } catch (_: Exception) {
            // PC offline, inacessível ou pin inválido: descarta silenciosamente sem enfileirar.
        }
    }

    private fun sendDismiss(notificationKey: String) {
        val (target, client) = getOrCreateTargetAndClient() ?: return
        val baseUrl = target.normalizedBaseUrl
        if (baseUrl.isEmpty()) return

        val requestBuilder = Request.Builder()
            .url(baseUrl + DISMISS_ENDPOINT_PATH)
            .header("Accept-Language", target.normalizedAcceptLanguage)
            .post(PreparedMirrorPayload.dismissJson(notificationKey).toRequestBody(JSON_MEDIA_TYPE))

        if (target.hasPinnedControl) {
            requestBuilder.header("Authorization", "Bearer ${target.normalizedCredential}")
        } else {
            val apiKey = target.normalizedApiKey
            if (apiKey != null) {
                requestBuilder.header("X-API-KEY", apiKey)
            }
        }

        try {
            client.newCall(requestBuilder.build()).execute().use { response ->
                response.body?.byteStream()?.use { stream ->
                    val buffer = ByteArray(512)
                    while (stream.read(buffer) != -1) {
                        // discard
                    }
                }
            }
        } catch (_: Exception) {
            // Best-effort dismiss sync.
        }
    }

    private fun getOrCreateTargetAndClient(): Pair<MirrorTargetConfig, OkHttpClient>? {
        var clientToClose: OkHttpClient? = null
        val result: Pair<MirrorTargetConfig, OkHttpClient>? = synchronized(stateLock) {
            if (!targetLoaded) {
                cachedTarget = try {
                    targetStore.load()
                } catch (_: Exception) {
                    null
                }
                targetLoaded = true
            }
            val target = cachedTarget ?: return@synchronized null
            if (activeClient != null && activeClientTarget == target) {
                return@synchronized Pair(target, activeClient!!)
            }
            clientToClose = activeClient
            activeClient = null
            activeClientTarget = null
            val created = try {
                clientFactory(target)
            } catch (_: Exception) {
                null
            } ?: return@synchronized null
            activeClient = created
            activeClientTarget = target
            Pair(target, created)
        }
        clientCloser(clientToClose)
        return result
    }

    private class NamedDaemonThreadFactory : ThreadFactory {
        override fun newThread(r: Runnable): Thread {
            return Thread(r, "command-native-notif-forwarder").apply {
                isDaemon = true
            }
        }
    }
}

/**
 * Singleton de produção usado por `CommandNotificationListenerService` e `MainActivity`.
 */
object NativeNotificationForwarder {
    @Volatile
    private var worker: NotificationForwarderWorker? = null

    private fun getOrCreateWorker(context: Context): NotificationForwarderWorker {
        val existing = worker
        if (existing != null) return existing
        return synchronized(this) {
            worker ?: NotificationForwarderWorker(
                targetStore = AndroidMirrorTargetStore(context.applicationContext),
            ).also { worker = it }
        }
    }

    fun forwardNotification(
        context: Context,
        notification: RawMirroredNotification,
    ): Boolean {
        return getOrCreateWorker(context).enqueue(notification)
    }

    fun forwardDismiss(
        context: Context,
        notificationKey: String,
    ) {
        getOrCreateWorker(context).enqueueDismiss(notificationKey)
    }

    fun updateTarget(context: Context, target: MirrorTargetConfig) {
        getOrCreateWorker(context).updateTarget(target)
    }

    fun clearTarget(context: Context) {
        val current = worker
        if (current != null) {
            current.clearTarget()
        } else {
            AndroidMirrorTargetStore(context.applicationContext).clear()
        }
    }

    fun resetConnectionAndCache() {
        worker?.resetConnectionAndCache()
    }
}
