package br.com.guimaraesdona.companion

import android.os.Handler
import android.os.Looper
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import java.util.concurrent.TimeUnit

/**
 * Lightweight OkHttp WebSocket client connecting the Android IME to the paired PC's
 * `/api/v1/remote-keyboard/ws` endpoint with pinned TLS and bounded backoff reconnect.
 */
class RemoteKeyboardWebSocketClient(
    private val targetStore: MirrorTargetStore,
    private val onEvent: (RemoteKeyboardKeyMapper.Action) -> Unit,
    private val onStateChanged: (State) -> Unit,
) {
    enum class State {
        UNCONFIGURED,
        CONNECTING,
        CONNECTED,
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var client: OkHttpClient? = null
    private var webSocket: WebSocket? = null
    private var active = false
    private var reconnectDelayMs = 1_500L

    private val reconnectRunnable = Runnable {
        if (active) connectInternal()
    }

    fun start() {
        if (active) return
        active = true
        reconnectDelayMs = 1_500L
        connectInternal()
    }

    fun stop() {
        active = false
        mainHandler.removeCallbacks(reconnectRunnable)
        webSocket?.close(1000, "IME closed")
        webSocket = null
        client?.dispatcher?.executorService?.shutdown()
        client = null
    }

    private fun connectInternal() {
        val target = targetStore.load()
        if (target == null || target.normalizedBaseUrl.isEmpty()) {
            notifyState(State.UNCONFIGURED)
            return
        }

        notifyState(State.CONNECTING)
        val wsUrl = buildWebSocketUrl(target.normalizedBaseUrl)
        val requestBuilder = Request.Builder().url(wsUrl)
        target.normalizedCredential?.let { cred ->
            requestBuilder.header("Authorization", "Bearer $cred")
        } ?: target.normalizedApiKey?.let { key ->
            requestBuilder.header("X-Api-Key", key)
        }

        val httpClient = try {
            PinnedTlsHttpClientFactory.createClient(target)
                .newBuilder()
                .readTimeout(0, TimeUnit.MILLISECONDS)
                .pingInterval(20, TimeUnit.SECONDS)
                .build()
        } catch (_: Exception) {
            scheduleReconnect()
            return
        }

        client?.dispatcher?.executorService?.shutdown()
        client = httpClient

        webSocket = httpClient.newWebSocket(requestBuilder.build(), object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                reconnectDelayMs = 1_500L
                notifyState(State.CONNECTED)
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                val action = RemoteKeyboardKeyMapper.parseJson(text)
                if (action != RemoteKeyboardKeyMapper.Action.Ignored) {
                    mainHandler.post { onEvent(action) }
                }
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                if (active) {
                    notifyState(State.CONNECTING)
                    scheduleReconnect()
                }
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                if (active) {
                    notifyState(State.CONNECTING)
                    scheduleReconnect()
                }
            }
        })
    }

    private fun scheduleReconnect() {
        mainHandler.removeCallbacks(reconnectRunnable)
        val delay = reconnectDelayMs
        reconnectDelayMs = (reconnectDelayMs * 2).coerceAtMost(15_000L)
        mainHandler.postDelayed(reconnectRunnable, delay)
    }

    private fun notifyState(state: State) {
        mainHandler.post { onStateChanged(state) }
    }

    companion object {
        internal fun buildWebSocketUrl(baseUrl: String): String {
            val trimmed = baseUrl.trim().trimEnd('/')
            val wsBase = when {
                trimmed.startsWith("https://", ignoreCase = true) ->
                    "wss://" + trimmed.substring(8)
                trimmed.startsWith("http://", ignoreCase = true) ->
                    "ws://" + trimmed.substring(7)
                else -> trimmed
            }
            return "$wsBase/api/v1/remote-keyboard/ws"
        }
    }
}
