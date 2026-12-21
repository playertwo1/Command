package br.com.guimaraesdona.companion

import okhttp3.ConnectionPool
import okhttp3.OkHttpClient
import java.net.URI
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.Locale
import java.util.concurrent.TimeUnit
import javax.net.ssl.HostnameVerifier
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSession
import javax.net.ssl.X509TrustManager

/**
 * Configuração do PC alvo ativo para encaminhamento nativo de notificações.
 */
data class MirrorTargetConfig(
    val baseUrl: String,
    val controlCertificatePin: String?,
    val apiKey: String?,
    val acceptLanguage: String,
    val controlCredential: String?,
) {
    val normalizedBaseUrl: String
        get() = baseUrl.trim().trimEnd('/')

    val normalizedPin: String?
        get() = controlCertificatePin?.trim()?.lowercase(Locale.US)?.takeIf { it.isNotEmpty() }

    val normalizedCredential: String?
        get() = controlCredential?.trim()?.takeIf { it.isNotEmpty() }

    val normalizedApiKey: String?
        get() = apiKey?.trim()?.takeIf { it.isNotEmpty() }

    val normalizedAcceptLanguage: String
        get() = acceptLanguage.trim().ifEmpty { "pt-BR" }

    val hasPinnedControl: Boolean
        get() = normalizedPin != null && normalizedCredential != null && isHttpsBaseUrl

    val isHttpsBaseUrl: Boolean
        get() = normalizedBaseUrl.lowercase(Locale.US).startsWith("https://")
}

/**
 * Constrói clientes OkHttp persistentes com pool de conexões keep-alive, timeouts de 5s
 * e certificate pinning SHA-256 DER exato (paridade com `pinned_tls_client_io.dart` e
 * `control_certificate_pin.dart`).
 */
object PinnedTlsHttpClientFactory {
    const val TIMEOUT_SECONDS = 5L
    private const val DEFAULT_CONTROL_PORT = 4788
    private const val MAX_IDLE_CONNECTIONS = 2
    private const val KEEP_ALIVE_MINUTES = 5L

    /**
     * Calcula o SHA-256 em hex minúsculo dos bytes DER de um certificado X.509.
     */
    fun sha256Hex(derBytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(derBytes)
        val hex = StringBuilder(digest.size * 2)
        for (b in digest) {
            hex.append(String.format(Locale.US, "%02x", b.toInt() and 0xFF))
        }
        return hex.toString()
    }

    /**
     * Verifica correspondência exata do pin SHA-256 DER em tempo constante.
     */
    fun matchesCertificatePin(certificateDer: ByteArray?, expectedPin: String?): Boolean {
        if (certificateDer == null || certificateDer.isEmpty()) return false
        val normalizedExpected = expectedPin?.trim()?.lowercase(Locale.US) ?: return false
        if (normalizedExpected.isEmpty()) return false
        val actual = sha256Hex(certificateDer)
        return MessageDigest.isEqual(
            actual.toByteArray(Charsets.US_ASCII),
            normalizedExpected.toByteArray(Charsets.US_ASCII),
        )
    }

    /**
     * Cria um `OkHttpClient` com pool persistente de conexões e pinning TLS quando
     * o alvo usa HTTPS com `controlCertificatePin`.
     */
    fun createClient(target: MirrorTargetConfig): OkHttpClient {
        val builder = OkHttpClient.Builder()
            .connectTimeout(TIMEOUT_SECONDS, TimeUnit.SECONDS)
            .readTimeout(TIMEOUT_SECONDS, TimeUnit.SECONDS)
            .writeTimeout(TIMEOUT_SECONDS, TimeUnit.SECONDS)
            .retryOnConnectionFailure(true)
            .connectionPool(ConnectionPool(MAX_IDLE_CONNECTIONS, KEEP_ALIVE_MINUTES, TimeUnit.MINUTES))

        val pin = target.normalizedPin
        if (target.isHttpsBaseUrl && pin != null) {
            val uri = try {
                URI(target.normalizedBaseUrl)
            } catch (_: Exception) {
                null
            }
            val expectedHost = uri?.host?.trim()?.lowercase(Locale.US)
                ?: throw IllegalArgumentException("Invalid HTTPS baseUrl for pinned TLS")
            val expectedPort = if (uri.port > 0) uri.port else DEFAULT_CONTROL_PORT

            val trustManager = PinnedCertificateTrustManager(pin)
            val sslContext = SSLContext.getInstance("TLS")
            sslContext.init(null, arrayOf(trustManager), SecureRandom())

            builder
                .sslSocketFactory(sslContext.socketFactory, trustManager)
                .hostnameVerifier(PinnedHostnameVerifier(expectedHost, expectedPort, pin))
        }

        return builder.build()
    }

    /**
     * Fecha o pool de conexões e encerra o executor interno de um `OkHttpClient` substituído/descartado.
     */
    fun closeClient(client: OkHttpClient?) {
        if (client == null) return
        try {
            client.dispatcher.cancelAll()
        } catch (_: Exception) {
        }
        try {
            client.connectionPool.evictAll()
        } catch (_: Exception) {
        }
        try {
            client.dispatcher.executorService.shutdown()
        } catch (_: Exception) {
        }
    }

    internal class PinnedCertificateTrustManager(
        private val expectedPin: String,
    ) : X509TrustManager {
        override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {
            throw CertificateException("Client certificates are not supported")
        }

        override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
            if (chain.isNullOrEmpty()) {
                throw CertificateException("Empty server certificate chain")
            }
            val leaf = chain[0]
            if (!matchesCertificatePin(leaf.encoded, expectedPin)) {
                throw CertificateException("Server certificate SHA-256 pin mismatch")
            }
        }

        override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
    }

    internal class PinnedHostnameVerifier(
        private val expectedHost: String,
        private val expectedPort: Int,
        private val expectedPin: String,
    ) : HostnameVerifier {
        override fun verify(hostname: String?, session: SSLSession?): Boolean {
            if (hostname.isNullOrBlank() || session == null) return false
            if (!hostname.trim().equals(expectedHost, ignoreCase = true)) return false
            if (session.peerPort > 0 && session.peerPort != expectedPort) return false
            val leaf = try {
                session.peerCertificates.firstOrNull() as? X509Certificate
            } catch (_: Exception) {
                null
            } ?: return false
            return matchesCertificatePin(leaf.encoded, expectedPin)
        }
    }
}
