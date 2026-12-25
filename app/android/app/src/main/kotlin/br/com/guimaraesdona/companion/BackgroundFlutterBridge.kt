package br.com.guimaraesdona.companion

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.widget.Toast
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * Executa ações rápidas (Wake-on-LAN, captura de tela, rotinas) em um FlutterEngine
 * headless para widgets de tela inicial e Quick Settings tiles, reutilizando a lógica
 * Dart (PcStore, CommandClient e WakeOnLanService) sem duplicar rede em Kotlin.
 */
object BackgroundFlutterBridge {
    private const val CHANNEL_NAME = "command/background_actions"
    private const val ENTRYPOINT_LIBRARY =
        "package:command/src/services/android_background_bridge.dart"
    private const val ENTRYPOINT_FUNCTION = "commandBackgroundEntryPoint"
    private const val TIMEOUT_MS = 20_000L
    private const val NOTIFICATION_TIMEOUT_MS = 6_000L
    private const val CALL_STATE_TIMEOUT_MS = 6_000L
    private const val MAX_NOTIFICATION_AGE_MS = 30_000L
    private const val MAX_PENDING_NOTIFICATIONS = 5

    data class ActionResult(
        val ok: Boolean,
        val message: String,
        val requiresForeground: Boolean = false,
        val routineId: String? = null,
        val errorCode: String? = null,
        val launchUri: String? = null,
    )

    private data class QueuedAction(
        val method: String,
        val args: Map<String, Any?>,
        val timeoutMs: Long,
        val postTimeMs: Long? = null,
        val callback: (ActionResult) -> Unit,
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private val queue = ArrayDeque<QueuedAction>()
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var dartReady = false
    private var running = false
    private var destroyRunnable: Runnable? = null

    fun executeAction(
        context: Context,
        action: String,
        routineId: String? = null,
        profileId: String? = null,
        buttonId: String? = null,
        clipboardText: String? = null,
        clipboardImageBytes: ByteArray? = null,
        clipboardImageMimeType: String? = null,
        showToast: Boolean = false,
        suppressForegroundNotification: Boolean = false,
        onComplete: (ActionResult) -> Unit = {},
    ) {
        val appContext = context.applicationContext
        val args = mutableMapOf<String, Any?>(
            "action" to action,
            "suppressForegroundNotification" to suppressForegroundNotification,
        )
        if (!routineId.isNullOrBlank()) {
            args["routineId"] = routineId
        }
        if (!profileId.isNullOrBlank()) {
            args["profileId"] = profileId
        }
        if (!buttonId.isNullOrBlank()) {
            args["buttonId"] = buttonId
        }
        if (clipboardText != null) {
            args["clipboardText"] = clipboardText
        }
        if (clipboardImageBytes != null && clipboardImageBytes.isNotEmpty()) {
            args["clipboardImageBytes"] = clipboardImageBytes
        }
        if (!clipboardImageMimeType.isNullOrBlank()) {
            args["clipboardImageMimeType"] = clipboardImageMimeType
        }
        mainHandler.post {
            queue.addLast(
                QueuedAction(
                    method = "executeAction",
                    args = args,
                    timeoutMs = TIMEOUT_MS,
                ) { result ->
                    if (showToast && result.message.isNotBlank()) {
                        Toast.makeText(appContext, result.message, Toast.LENGTH_SHORT).show()
                    }
                    onComplete(result)
                },
            )
            ensureEngine(appContext)
            if (dartReady && !running) {
                drainNext(appContext)
            }
        }
    }

    /**
     * Encaminha uma notificação permitida para o PC em segundo plano.
     * Nunca exibe Toast local e descarta alertas se a fila estiver cheia ou >30s antigos.
     */
    fun forwardNotification(
        context: Context,
        payload: Map<String, Any>,
    ) {
        val appContext = context.applicationContext
        val postTimeMs = (payload["postTimeMs"] as? Number)?.toLong() ?: System.currentTimeMillis()
        if (System.currentTimeMillis() - postTimeMs > MAX_NOTIFICATION_AGE_MS) {
            return
        }
        mainHandler.post {
            val pendingNotifications = queue.count { it.method == "mirrorNotification" }
            if (pendingNotifications >= MAX_PENDING_NOTIFICATIONS) {
                return@post
            }
            queue.addLast(
                QueuedAction(
                    method = "mirrorNotification",
                    args = payload,
                    timeoutMs = NOTIFICATION_TIMEOUT_MS,
                    postTimeMs = postTimeMs,
                ) { _ -> },
            )
            ensureEngine(appContext)
            if (dartReady && !running) {
                drainNext(appContext)
            }
        }
    }

    /**
     * Encaminha uma transição de estado de ligação (`ringing`, `offhook`, `idle`) para o PC
     * em segundo plano via motor headless Flutter. Substitui eventos pendentes antigos para
     * garantir que o estado mais recente (como `idle`) nunca fique preso atrás de um antigo.
     */
    fun forwardCallState(
        context: Context,
        payload: Map<String, Any>,
    ) {
        val appContext = context.applicationContext
        val eventTimeMs = (payload["eventTimeMs"] as? Number)?.toLong() ?: System.currentTimeMillis()
        mainHandler.post {
            queue.removeAll { it.method == "callStateChanged" }
            queue.addLast(
                QueuedAction(
                    method = "callStateChanged",
                    args = payload,
                    timeoutMs = CALL_STATE_TIMEOUT_MS,
                    postTimeMs = eventTimeMs,
                ) { _ -> },
            )
            ensureEngine(appContext)
            if (dartReady && !running) {
                drainNext(appContext)
            }
        }
    }

    private fun ensureEngine(appContext: Context) {
        cancelScheduledDestroy()
        if (engine != null) return

        val loader = FlutterInjector.instance().flutterLoader()
        if (!loader.initialized()) {
            loader.startInitialization(appContext)
        }
        loader.ensureInitializationComplete(appContext, null)

        val newEngine = FlutterEngine(appContext)
        val methodChannel = MethodChannel(newEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
        methodChannel.setMethodCallHandler { call, result ->
            if (call.method == "ready") {
                dartReady = true
                result.success(null)
                if (!running) {
                    drainNext(appContext)
                }
            } else {
                result.notImplemented()
            }
        }

        engine = newEngine
        channel = methodChannel
        dartReady = false

        val entrypoint = DartExecutor.DartEntrypoint(
            loader.findAppBundlePath(),
            ENTRYPOINT_LIBRARY,
            ENTRYPOINT_FUNCTION,
        )
        newEngine.dartExecutor.executeDartEntrypoint(entrypoint)
    }

    private fun drainNext(appContext: Context) {
        val next = queue.removeFirstOrNull()
        if (next == null) {
            running = false
            scheduleDestroy()
            return
        }

        val postTimeMs = next.postTimeMs
        if (postTimeMs != null && System.currentTimeMillis() - postTimeMs > MAX_NOTIFICATION_AGE_MS) {
            next.callback(ActionResult(false, ""))
            drainNext(appContext)
            return
        }

        val activeChannel = channel
        if (activeChannel == null) {
            next.callback(
                ActionResult(false, appContext.getString(R.string.bg_engine_unavailable)),
            )
            drainNext(appContext)
            return
        }

        running = true
        var completed = false

        val timeoutTask = Runnable {
            if (!completed) {
                completed = true
                next.callback(
                    ActionResult(false, appContext.getString(R.string.bg_action_timeout)),
                )
                drainNext(appContext)
            }
        }
        mainHandler.postDelayed(timeoutTask, next.timeoutMs)

        activeChannel.invokeMethod(
            next.method,
            next.args,
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (completed) return
                    completed = true
                    mainHandler.removeCallbacks(timeoutTask)
                    val map = result as? Map<*, *>
                    val ok = map?.get("ok") as? Boolean ?: false
                    val message = map?.get("message") as? String
                        ?: appContext.getString(
                            if (ok) R.string.bg_action_completed else R.string.bg_action_failed,
                        )
                    val requiresForeground = map?.get("requiresForeground") as? Boolean ?: false
                    val routineId = map?.get("routineId") as? String
                    val errorCode = map?.get("errorCode") as? String
                    val launchUri = map?.get("launchUri") as? String
                    next.callback(
                        ActionResult(
                            ok = ok,
                            message = message,
                            requiresForeground = requiresForeground,
                            routineId = routineId,
                            errorCode = errorCode,
                            launchUri = launchUri,
                        ),
                    )
                    drainNext(appContext)
                }

                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                    if (completed) return
                    completed = true
                    mainHandler.removeCallbacks(timeoutTask)
                    next.callback(
                        ActionResult(
                            false,
                            errorMessage
                                ?: appContext.getString(R.string.bg_action_error, errorCode),
                        ),
                    )
                    drainNext(appContext)
                }

                override fun notImplemented() {
                    if (completed) return
                    completed = true
                    mainHandler.removeCallbacks(timeoutTask)
                    next.callback(
                        ActionResult(false, appContext.getString(R.string.bg_action_unsupported)),
                    )
                    drainNext(appContext)
                }
            },
        )
    }

    private fun scheduleDestroy() {
        cancelScheduledDestroy()
        val runnable = Runnable {
            if (queue.isEmpty() && !running) {
                channel?.setMethodCallHandler(null)
                channel = null
                engine?.destroy()
                engine = null
                dartReady = false
            }
        }
        destroyRunnable = runnable
        mainHandler.postDelayed(runnable, 3_000L)
    }

    private fun cancelScheduledDestroy() {
        destroyRunnable?.let(mainHandler::removeCallbacks)
        destroyRunnable = null
    }
}
