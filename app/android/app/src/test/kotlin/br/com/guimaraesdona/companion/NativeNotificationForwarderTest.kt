package br.com.guimaraesdona.companion

import okhttp3.OkHttpClient
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.BeforeClass
import org.junit.Test
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.KeyStore
import java.security.cert.X509Certificate
import java.util.Locale
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLServerSocket
import javax.net.ssl.SSLSocket

class NativeNotificationForwarderTest {

    companion object {
        private lateinit var serverSslContext: SSLContext
        private lateinit var serverCertPin: String
        private lateinit var serverCertDer: ByteArray

        @JvmStatic
        @BeforeClass
        fun setUpTlsMaterial() {
            val keystoreFile = File.createTempFile("command-test-tls-", ".p12")
            keystoreFile.delete()
            keystoreFile.deleteOnExit()
            val password = "changeit"

            val keytoolBin = File(System.getProperty("java.home"), "bin/keytool").absolutePath
            val process = ProcessBuilder(
                keytoolBin,
                "-genkeypair",
                "-alias", "command-test",
                "-keyalg", "RSA",
                "-keysize", "2048",
                "-validity", "365",
                "-storetype", "PKCS12",
                "-keystore", keystoreFile.absolutePath,
                "-storepass", password,
                "-dname", "CN=127.0.0.1, O=CommandTest",
                "-ext", "SAN=IP:127.0.0.1,DNS:localhost",
            ).redirectErrorStream(true).start()

            val output = process.inputStream.bufferedReader().readText()
            val exitCode = process.waitFor()
            check(exitCode == 0) { "keytool failed ($exitCode): $output" }

            val keyStore = KeyStore.getInstance("PKCS12")
            FileInputStream(keystoreFile).use { fis ->
                keyStore.load(fis, password.toCharArray())
            }
            val cert = keyStore.getCertificate("command-test") as X509Certificate
            serverCertDer = cert.encoded
            serverCertPin = PinnedTlsHttpClientFactory.sha256Hex(serverCertDer)

            val kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm())
            kmf.init(keyStore, password.toCharArray())

            serverSslContext = SSLContext.getInstance("TLS").apply {
                init(kmf.keyManagers, null, null)
            }
        }
    }

    private data class RecordedHttpRequest(
        val method: String,
        val path: String,
        val headers: Map<String, String>,
        val body: String,
        val receivedAtNanos: Long,
    )

    private class InMemoryTargetStore(
        initial: MirrorTargetConfig? = null,
    ) : MirrorTargetStore {
        @Volatile
        var current: MirrorTargetConfig? = initial
        val loadCount = AtomicInteger(0)
        val saveCount = AtomicInteger(0)
        val clearCount = AtomicInteger(0)

        override fun load(): MirrorTargetConfig? {
            loadCount.incrementAndGet()
            return current
        }

        override fun save(target: MirrorTargetConfig) {
            saveCount.incrementAndGet()
            current = target
        }

        override fun clear() {
            clearCount.incrementAndGet()
            current = null
        }
    }

    /**
     * Servidor HTTP/1.1 keep-alive local (TLS ou plain HTTP) que contabiliza conexões TCP,
     * handshakes TLS e todas as requisições recebidas.
     */
    private class LocalKeepAliveServer(
        private val useTls: Boolean,
        private val sslContext: SSLContext? = null,
        private val responseDelayMs: Long = 0L,
    ) : AutoCloseable {
        private val serverSocket: ServerSocket = if (useTls) {
            (sslContext!!.serverSocketFactory.createServerSocket(
                0,
                50,
                InetAddress.getByName("127.0.0.1"),
            ) as SSLServerSocket)
        } else {
            ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        }

        val port: Int get() = serverSocket.localPort
        val acceptedSockets = AtomicInteger(0)
        val tlsHandshakes = AtomicInteger(0)
        val requests = CopyOnWriteArrayList<RecordedHttpRequest>()

        @Volatile
        private var running = true
        private var expectedLatch: CountDownLatch? = null
        private val pool = Executors.newCachedThreadPool()

        init {
            pool.execute {
                while (running) {
                    val socket = try {
                        serverSocket.accept()
                    } catch (_: Exception) {
                        break
                    }
                    acceptedSockets.incrementAndGet()
                    pool.execute { handleConnection(socket) }
                }
            }
        }

        fun expectRequests(count: Int): CountDownLatch {
            val latch = CountDownLatch(count)
            expectedLatch = latch
            return latch
        }

        private fun handleConnection(socket: Socket) {
            socket.use { s ->
                s.tcpNoDelay = true
                s.soTimeout = 5_000
                if (s is SSLSocket) {
                    try {
                        s.startHandshake()
                        tlsHandshakes.incrementAndGet()
                    } catch (_: Exception) {
                        return
                    }
                }
                val input = BufferedInputStream(s.getInputStream())
                val output = s.getOutputStream()
                try {
                    while (running && !s.isClosed) {
                        val req = readHttpRequest(input) ?: break
                        if (responseDelayMs > 0L) {
                            Thread.sleep(responseDelayMs)
                        }
                        requests.add(req)
                        expectedLatch?.countDown()
                        val responseBody = """{"accepted":true,"displayed":true,"status":"displayed"}"""
                        val responseBytes = responseBody.toByteArray(Charsets.UTF_8)
                        val responseHead = buildString {
                            append("HTTP/1.1 200 OK\r\n")
                            append("Content-Type: application/json\r\n")
                            append("Content-Length: ").append(responseBytes.size).append("\r\n")
                            append("Connection: keep-alive\r\n")
                            append("\r\n")
                        }
                        output.write(responseHead.toByteArray(Charsets.US_ASCII))
                        output.write(responseBytes)
                        output.flush()
                    }
                } catch (_: Exception) {
                    // Client closed connection during shutdown or eviction.
                }
            }
        }

        private fun readHttpRequest(input: BufferedInputStream): RecordedHttpRequest? {
            val requestLine = readLine(input) ?: return null
            if (requestLine.isEmpty()) return null
            val parts = requestLine.split(' ')
            if (parts.size < 2) return null
            val method = parts[0]
            val path = parts[1]

            val headers = LinkedHashMap<String, String>()
            while (true) {
                val line = readLine(input) ?: return null
                if (line.isEmpty()) break
                val colon = line.indexOf(':')
                if (colon > 0) {
                    val name = line.substring(0, colon).trim().lowercase(Locale.US)
                    val value = line.substring(colon + 1).trim()
                    headers[name] = value
                }
            }

            val contentLength = headers["content-length"]?.toIntOrNull() ?: 0
            val bodyBytes = ByteArray(contentLength)
            var offset = 0
            while (offset < contentLength) {
                val read = input.read(bodyBytes, offset, contentLength - offset)
                if (read <= 0) break
                offset += read
            }
            return RecordedHttpRequest(
                method = method,
                path = path,
                headers = headers,
                body = String(bodyBytes, 0, offset, Charsets.UTF_8),
                receivedAtNanos = System.nanoTime(),
            )
        }

        private fun readLine(input: BufferedInputStream): String? {
            val baos = ByteArrayOutputStream()
            var prev = -1
            while (true) {
                val b = input.read()
                if (b == -1) {
                    return if (baos.size() == 0) null else baos.toString("US-ASCII")
                }
                if (b == '\n'.code) {
                    val bytes = baos.toByteArray()
                    val len = if (prev == '\r'.code && bytes.isNotEmpty()) bytes.size - 1 else bytes.size
                    return String(bytes, 0, len, Charsets.US_ASCII)
                }
                baos.write(b)
                prev = b
            }
        }

        override fun close() {
            running = false
            try {
                serverSocket.close()
            } catch (_: Exception) {
            }
            pool.shutdownNow()
        }
    }

    @Test
    fun sanitizerMasksSensitiveTextAndTruncatesToExactLimits() {
        val now = 1_700_000_000_000L
        val longApp = "AppName " + "A".repeat(100)
        val longTitle = "User C:\\Users\\rafael\\file " + "T".repeat(140)
        val longText =
            "Hosts 192.168.1.42 10.0.0.9 172.20.5.11 token=secret123 password: mypass bearer: tok999 " +
                "B".repeat(520)

        val prepared = NotificationMirrorPayloadSanitizer.prepare(
            notificationKey = "0|com.whatsapp|1|null|100",
            packageName = "com.whatsapp",
            appLabel = longApp,
            title = longTitle,
            text = longText,
            postTimeMs = now - 1_000L,
            nowMs = now,
        )

        assertNotNull(prepared)
        prepared!!
        assertEquals(80, prepared.appLabel.length)
        assertTrue(prepared.appLabel.endsWith("…"))

        assertEquals(120, prepared.title.length)
        assertTrue(prepared.title.endsWith("…"))
        assertFalse(prepared.title.contains("rafael"))
        assertTrue(prepared.title.contains("""C:\Users\***"""))

        assertEquals(500, prepared.text.length)
        assertTrue(prepared.text.endsWith("…"))
        assertFalse(prepared.text.contains("192.168.1.42"))
        assertFalse(prepared.text.contains("10.0.0.9"))
        assertFalse(prepared.text.contains("172.20.5.11"))
        assertFalse(prepared.text.contains("secret123"))
        assertFalse(prepared.text.contains("mypass"))
        assertFalse(prepared.text.contains("tok999"))
        assertTrue(prepared.text.contains("192.168.*.***"))
        assertTrue(prepared.text.contains("10.*.*.***"))
        assertTrue(prepared.text.contains("172.*.*.***"))
        assertTrue(prepared.text.contains("token=***"))
        assertTrue(prepared.text.contains("password=***"))
        assertTrue(prepared.text.contains("bearer=***"))
    }

    @Test
    fun sanitizerDropsOwnPackageEmptyAndStalePayloads() {
        val now = 1_700_000_000_000L

        assertNull(
            NotificationMirrorPayloadSanitizer.prepare(
                notificationKey = "k1",
                packageName = NotificationMirrorPayloadSanitizer.COMMAND_PACKAGE_NAME,
                appLabel = "Command",
                title = "Alert",
                text = "Body",
                postTimeMs = now,
                nowMs = now,
            ),
        )

        assertNull(
            NotificationMirrorPayloadSanitizer.prepare(
                notificationKey = "k2",
                packageName = "com.whatsapp",
                appLabel = "WhatsApp",
                title = "Alice",
                text = "Too old",
                postTimeMs = now - 30_001L,
                nowMs = now,
            ),
        )

        assertNull(
            NotificationMirrorPayloadSanitizer.prepare(
                notificationKey = "k3",
                packageName = "com.whatsapp",
                appLabel = "WhatsApp",
                title = "   ",
                text = "",
                postTimeMs = now,
                nowMs = now,
            ),
        )
    }

    @Test
    fun certificatePinHelperMatchesAndRejectsDerBytes() {
        assertTrue(PinnedTlsHttpClientFactory.matchesCertificatePin(serverCertDer, serverCertPin))
        assertTrue(
            PinnedTlsHttpClientFactory.matchesCertificatePin(
                serverCertDer,
                serverCertPin.uppercase(Locale.US),
            ),
        )
        assertFalse(
            PinnedTlsHttpClientFactory.matchesCertificatePin(
                serverCertDer,
                "0".repeat(64),
            ),
        )
        assertFalse(PinnedTlsHttpClientFactory.matchesCertificatePin(null, serverCertPin))
    }

    @Test
    fun pinnedHttpsAcceptsValidPinSendsBearerAndReusesSingleTlsConnectionAcross20Notifications() {
        LocalKeepAliveServer(useTls = true, sslContext = serverSslContext).use { server ->
            val store = InMemoryTargetStore(
                MirrorTargetConfig(
                    baseUrl = "https://127.0.0.1:${server.port}",
                    controlCertificatePin = serverCertPin,
                    apiKey = "legacy-should-not-be-sent",
                    acceptLanguage = "en",
                    controlCredential = "device-bearer-token-123",
                ),
            )
            val now = AtomicLong(1_700_000_000_000L)
            val worker = NotificationForwarderWorker(
                targetStore = store,
                clockMs = { now.get() },
            )
            try {
                val count = 20
                val latch = server.expectRequests(count)
                val enqueueDurationsNs = LongArray(count)
                val sentTimesNs = LongArray(count)

                for (i in 0 until count) {
                    val t0 = System.nanoTime()
                    sentTimesNs[i] = t0
                    val accepted = worker.enqueue(
                        RawMirroredNotification(
                            notificationKey = "k-$i",
                            packageName = "com.whatsapp",
                            appLabel = "WhatsApp",
                            title = "Alice",
                            text = "Message #$i from 192.168.1.50",
                            postTimeMs = now.get(),
                        ),
                    )
                    enqueueDurationsNs[i] = System.nanoTime() - t0
                    assertTrue("Notification $i should be enqueued", accepted)
                    // Wait for each sequential notification so it mirrors spaced arrivals over keep-alive.
                    val deadline = System.currentTimeMillis() + 5_000L
                    while (server.requests.size <= i && System.currentTimeMillis() < deadline) {
                        Thread.sleep(5)
                    }
                }

                assertTrue("All 20 notifications must be delivered", latch.await(10, TimeUnit.SECONDS))
                assertEquals(count, server.requests.size)
                assertEquals("Must reuse 1 TLS handshake across 20 notifications", 1, server.tlsHandshakes.get())
                assertEquals("Must reuse 1 TCP socket across 20 notifications", 1, server.acceptedSockets.get())
                assertEquals("Must read target store only once (cached in memory)", 1, store.loadCount.get())

                val first = server.requests.first()
                assertEquals("POST", first.method)
                assertEquals("/api/v1/notifications/mirror", first.path)
                assertEquals("Bearer device-bearer-token-123", first.headers["authorization"])
                assertNull("X-API-KEY must not be sent on pinned HTTPS", first.headers["x-api-key"])
                assertEquals("en", first.headers["accept-language"])
                assertFalse(first.body.contains("192.168.1.50"))
                assertTrue(first.body.contains("192.168.*.***"))

                val latenciesMs = (0 until count).map { i ->
                    (server.requests[i].receivedAtNanos - sentTimesNs[i]) / 1_000_000.0
                }.sorted()
                val maxEnqueueMs = enqueueDurationsNs.maxOrNull()!! / 1_000_000.0
                val p50Ms = latenciesMs[count / 2]
                val p95Ms = latenciesMs[(count * 95) / 100]
                println(
                    String.format(
                        Locale.US,
                        "[BENCHMARK 20-sequential] handshakes=%d sockets=%d storeReads=%d maxEnqueueMs=%.3f p50Ms=%.3f p95Ms=%.3f",
                        server.tlsHandshakes.get(),
                        server.acceptedSockets.get(),
                        store.loadCount.get(),
                        maxEnqueueMs,
                        p50Ms,
                        p95Ms,
                    ),
                )
                assertTrue("Enqueue time must be < 5ms (was $maxEnqueueMs ms)", maxEnqueueMs < 5.0)
            } finally {
                worker.shutdown()
            }
        }
    }

    @Test
    fun pinnedHttpsRejectsWrongCertificatePinSilently() {
        LocalKeepAliveServer(useTls = true, sslContext = serverSslContext).use { server ->
            val store = InMemoryTargetStore(
                MirrorTargetConfig(
                    baseUrl = "https://127.0.0.1:${server.port}",
                    controlCertificatePin = "f".repeat(64),
                    apiKey = null,
                    acceptLanguage = "pt-BR",
                    controlCredential = "cred-secret",
                ),
            )
            val now = 1_700_000_000_000L
            val worker = NotificationForwarderWorker(
                targetStore = store,
                clockMs = { now },
            )
            try {
                assertTrue(
                    worker.enqueue(
                        RawMirroredNotification(
                            notificationKey = "k-bad-pin",
                            packageName = "com.whatsapp",
                            appLabel = "WhatsApp",
                            title = "Alice",
                            text = "Should be rejected by pin",
                            postTimeMs = now,
                        ),
                    ),
                )
                Thread.sleep(400)
                assertEquals("Wrong pin must never deliver HTTP request", 0, server.requests.size)
            } finally {
                worker.shutdown()
            }
        }
    }

    @Test
    fun unpinnedHttpSendsApiKeyAndAcceptLanguageWithoutBearer() {
        LocalKeepAliveServer(useTls = false).use { server ->
            val store = InMemoryTargetStore(
                MirrorTargetConfig(
                    baseUrl = "http://127.0.0.1:${server.port}",
                    controlCertificatePin = null,
                    apiKey = "legacy-api-key-789",
                    acceptLanguage = "pt-BR",
                    controlCredential = null,
                ),
            )
            val now = 1_700_000_000_000L
            val worker = NotificationForwarderWorker(
                targetStore = store,
                clockMs = { now },
            )
            try {
                val latch = server.expectRequests(1)
                assertTrue(
                    worker.enqueue(
                        RawMirroredNotification(
                            notificationKey = "k-http",
                            packageName = "com.whatsapp",
                            appLabel = "WhatsApp",
                            title = "Bob",
                            text = "Hello HTTP",
                            postTimeMs = now,
                        ),
                    ),
                )
                assertTrue(latch.await(5, TimeUnit.SECONDS))
                val req = server.requests.single()
                assertEquals("legacy-api-key-789", req.headers["x-api-key"])
                assertNull(req.headers["authorization"])
                assertEquals("pt-BR", req.headers["accept-language"])
            } finally {
                worker.shutdown()
            }
        }
    }

    @Test
    fun enforcesMax5PendingQueueLimitAndDropsStaleAlerts() {
        LocalKeepAliveServer(useTls = true, sslContext = serverSslContext, responseDelayMs = 150L).use { server ->
            val store = InMemoryTargetStore(
                MirrorTargetConfig(
                    baseUrl = "https://127.0.0.1:${server.port}",
                    controlCertificatePin = serverCertPin,
                    apiKey = null,
                    acceptLanguage = "en",
                    controlCredential = "burst-cred",
                ),
            )
            val now = AtomicLong(1_700_000_000_000L)
            val worker = NotificationForwarderWorker(
                targetStore = store,
                clockMs = { now.get() },
            )
            try {
                // Stale (>30s) is rejected immediately at enqueue time.
                assertFalse(
                    worker.enqueue(
                        RawMirroredNotification(
                            notificationKey = "k-stale",
                            packageName = "com.whatsapp",
                            appLabel = "WhatsApp",
                            title = "Old",
                            text = "Expired",
                            postTimeMs = now.get() - 31_000L,
                        ),
                    ),
                )

                // Burst of 10 notifications while server holds each request for 150ms:
                // at most 1 in-flight + 5 pending = 6 accepted, remaining >= 4 dropped.
                var acceptedCount = 0
                val t0 = System.nanoTime()
                for (i in 0 until 10) {
                    if (worker.enqueue(
                            RawMirroredNotification(
                                notificationKey = "burst-$i",
                                packageName = "com.whatsapp",
                                appLabel = "WhatsApp",
                                title = "Burst",
                                text = "Item $i",
                                postTimeMs = now.get(),
                            ),
                        )
                    ) {
                        acceptedCount++
                    }
                }
                val burstEnqueueTotalMs = (System.nanoTime() - t0) / 1_000_000.0

                assertTrue(
                    "Burst should drop excess beyond 5 pending (accepted=$acceptedCount)",
                    acceptedCount in 5..6,
                )

                val deadline = System.currentTimeMillis() + 5_000L
                while (server.requests.size < acceptedCount && System.currentTimeMillis() < deadline) {
                    Thread.sleep(20)
                }
                assertEquals(acceptedCount, server.requests.size)
                assertEquals(1, server.tlsHandshakes.get())
                assertEquals(1, server.acceptedSockets.get())
                println(
                    String.format(
                        Locale.US,
                        "[BENCHMARK 10-burst] accepted=%d dropped=%d handshakes=%d sockets=%d totalEnqueueMs=%.3f",
                        acceptedCount,
                        10 - acceptedCount,
                        server.tlsHandshakes.get(),
                        server.acceptedSockets.get(),
                        burstEnqueueTotalMs,
                    ),
                )
            } finally {
                worker.shutdown()
            }
        }
    }

    @Test
    fun updateTargetClearTargetAndResetClosePreviousClientAndClearCache() {
        LocalKeepAliveServer(useTls = false).use { serverA ->
            LocalKeepAliveServer(useTls = false).use { serverB ->
                val store = InMemoryTargetStore(
                    MirrorTargetConfig(
                        baseUrl = "http://127.0.0.1:${serverA.port}",
                        controlCertificatePin = null,
                        apiKey = "key-A",
                        acceptLanguage = "pt-BR",
                        controlCredential = null,
                    ),
                )
                val closedClients = AtomicInteger(0)
                val now = 1_700_000_000_000L
                val worker = NotificationForwarderWorker(
                    targetStore = store,
                    clockMs = { now },
                    clientCloser = { client: OkHttpClient? ->
                        if (client != null) {
                            closedClients.incrementAndGet()
                            PinnedTlsHttpClientFactory.closeClient(client)
                        }
                    },
                )
                try {
                    val latchA = serverA.expectRequests(1)
                    worker.enqueue(
                        RawMirroredNotification("k1", "com.whatsapp", "WhatsApp", "A", "To A", now),
                    )
                    assertTrue(latchA.await(5, TimeUnit.SECONDS))
                    assertTrue(worker.hasCachedTargetForTesting())
                    assertTrue(worker.hasActiveClientForTesting())

                    // Switching active PC closes previous client and routes next alert to PC B immediately.
                    worker.updateTarget(
                        MirrorTargetConfig(
                            baseUrl = "http://127.0.0.1:${serverB.port}",
                            controlCertificatePin = null,
                            apiKey = "key-B",
                            acceptLanguage = "en",
                            controlCredential = null,
                        ),
                    )
                    assertEquals(1, closedClients.get())
                    assertFalse(worker.hasActiveClientForTesting())

                    val latchB = serverB.expectRequests(1)
                    worker.enqueue(
                        RawMirroredNotification("k2", "com.whatsapp", "WhatsApp", "B", "To B", now),
                    )
                    assertTrue(latchB.await(5, TimeUnit.SECONDS))
                    assertEquals("key-B", serverB.requests.single().headers["x-api-key"])

                    // Disabling mirroring / onListenerDisconnected resets cache and closes pool.
                    worker.resetConnectionAndCache()
                    assertEquals(2, closedClients.get())
                    assertFalse(worker.hasCachedTargetForTesting())
                    assertFalse(worker.hasActiveClientForTesting())

                    // Removing active PC clears store and cache.
                    worker.clearTarget()
                    assertNull(store.current)
                    assertEquals(1, store.clearCount.get())
                } finally {
                    worker.shutdown()
                }
            }
        }
    }
}
