package br.com.guimaraesdona.companion

import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

data class MirroredActionPayload(
    val index: Int,
    val title: String,
    val hasRemoteInput: Boolean,
    val replyPlaceholder: String? = null,
)

/**
 * Payload sanitizado e truncado pronto para envio em `POST /api/v1/notifications/mirror`.
 * Nunca deve ter [title] ou [text] gravados em disco ou em logs.
 */
data class PreparedMirrorPayload(
    val notificationKey: String,
    val packageName: String,
    val appLabel: String,
    val title: String,
    val text: String,
    val timestampIsoUtc: String,
    val actions: List<MirroredActionPayload> = emptyList(),
    val canReply: Boolean = false,
    val replyPlaceholder: String? = null,
) {
    fun toJson(): String {
        val sb = StringBuilder(320)
        sb.append('{')
        sb.append("\"notificationKey\":\"").append(escapeJson(notificationKey)).append("\",")
        sb.append("\"packageName\":\"").append(escapeJson(packageName)).append("\",")
        sb.append("\"appLabel\":\"").append(escapeJson(appLabel)).append("\",")
        sb.append("\"title\":\"").append(escapeJson(title)).append("\",")
        sb.append("\"text\":\"").append(escapeJson(text)).append("\",")
        sb.append("\"timestamp\":\"").append(escapeJson(timestampIsoUtc)).append("\",")
        sb.append("\"canReply\":").append(canReply)
        if (!replyPlaceholder.isNullOrEmpty()) {
            sb.append(",\"replyPlaceholder\":\"").append(escapeJson(replyPlaceholder)).append('"')
        }
        if (actions.isNotEmpty()) {
            sb.append(",\"actions\":[")
            actions.forEachIndexed { i, action ->
                if (i > 0) sb.append(',')
                sb.append("{\"index\":").append(action.index)
                sb.append(",\"title\":\"").append(escapeJson(action.title)).append('"')
                sb.append(",\"hasRemoteInput\":").append(action.hasRemoteInput)
                if (!action.replyPlaceholder.isNullOrEmpty()) {
                    sb.append(",\"replyPlaceholder\":\"").append(escapeJson(action.replyPlaceholder)).append('"')
                }
                sb.append('}')
            }
            sb.append(']')
        }
        sb.append('}')
        return sb.toString()
    }

    companion object {
        fun dismissJson(notificationKey: String): String {
            return "{\"notificationKey\":\"${escapeJson(notificationKey)}\"}"
        }

        fun escapeJson(value: String): String {
            val sb = StringBuilder(value.length + 8)
            for (ch in value) {
                when (ch) {
                    '"' -> sb.append("\\\"")
                    '\\' -> sb.append("\\\\")
                    '\b' -> sb.append("\\b")
                    '\u000C' -> sb.append("\\f")
                    '\n' -> sb.append("\\n")
                    '\r' -> sb.append("\\r")
                    '\t' -> sb.append("\\t")
                    else -> {
                        if (ch.code < 0x20) {
                            sb.append(String.format(Locale.US, "\\u%04x", ch.code))
                        } else {
                            sb.append(ch)
                        }
                    }
                }
            }
            return sb.toString()
        }
    }
}

/**
 * Replica as regras de validação, mascaramento de dados sensíveis e truncagem de
 * `NotificationMirroringService.prepareMirrorPayload` e
 * `MobileNotificationService.sanitizeNotificationText`.
 *
 * Nunca grava nem loga título ou corpo de notificações.
 */
object NotificationMirrorPayloadSanitizer {
    const val COMMAND_PACKAGE_NAME = "br.com.guimaraesdona.companion"
    const val MAX_NOTIFICATION_AGE_MS = 30_000L
    const val MAX_APP_LABEL_LENGTH = 80
    const val MAX_TITLE_LENGTH = 120
    const val MAX_BODY_LENGTH = 500

    private val WINDOWS_USER_PATH_REGEX =
        Regex("""[A-Za-z]:\\Users\\[^\s\\]+""", RegexOption.IGNORE_CASE)
    private val PRIVATE_IP_192_REGEX =
        Regex("""\b192\.168\.\d{1,3}\.\d{1,3}\b""")
    private val PRIVATE_IP_10_REGEX =
        Regex("""\b10\.\d{1,3}\.\d{1,3}\.\d{1,3}\b""")
    private val PRIVATE_IP_172_REGEX =
        Regex("""\b172\.(1[6-9]|2\d|3[0-1])\.\d{1,3}\.\d{1,3}\b""")
    private val SECRET_TOKEN_REGEX =
        Regex("""(key|token|password|secret|bearer)\s*[:=]\s*[^\s,]+""", RegexOption.IGNORE_CASE)

    fun sanitizeNotificationText(input: String): String {
        if (input.isEmpty()) return input
        var sanitized = input
        sanitized = WINDOWS_USER_PATH_REGEX.replace(sanitized) { """C:\Users\***""" }
        sanitized = PRIVATE_IP_192_REGEX.replace(sanitized) { "192.168.*.***" }
        sanitized = PRIVATE_IP_10_REGEX.replace(sanitized) { "10.*.*.***" }
        sanitized = PRIVATE_IP_172_REGEX.replace(sanitized) { "172.*.*.***" }
        sanitized = SECRET_TOKEN_REGEX.replace(sanitized) { match ->
            "${match.groupValues[1]}=***"
        }
        return sanitized
    }

    fun prepare(
        notificationKey: String,
        packageName: String,
        appLabel: String,
        title: String,
        text: String,
        postTimeMs: Long,
        nowMs: Long = System.currentTimeMillis(),
        ownPackageName: String = COMMAND_PACKAGE_NAME,
    ): PreparedMirrorPayload? {
        val cleanKey = notificationKey.trim()
        val cleanPkg = packageName.trim()
        if (cleanKey.isEmpty() ||
            cleanPkg.isEmpty() ||
            cleanPkg == COMMAND_PACKAGE_NAME ||
            cleanPkg == ownPackageName
        ) {
            return null
        }

        if (nowMs - postTimeMs > MAX_NOTIFICATION_AGE_MS) {
            return null
        }

        val rawAppLabel = appLabel.trim().ifEmpty { cleanPkg }
        val safeAppLabel = truncate(sanitizeNotificationText(rawAppLabel), MAX_APP_LABEL_LENGTH)
        val safeTitle = truncate(sanitizeNotificationText(title.trim()), MAX_TITLE_LENGTH)
        val safeText = truncate(sanitizeNotificationText(text.trim()), MAX_BODY_LENGTH)

        if (safeTitle.isEmpty() && safeText.isEmpty()) {
            return null
        }

        return PreparedMirrorPayload(
            notificationKey = cleanKey,
            packageName = cleanPkg,
            appLabel = safeAppLabel,
            title = safeTitle,
            text = safeText,
            timestampIsoUtc = formatUtcIso8601(postTimeMs),
        )
    }

    internal fun truncate(value: String, maxLength: Int): String {
        if (value.length <= maxLength) return value
        if (maxLength <= 1) return value.substring(0, maxLength)
        return value.substring(0, maxLength - 1) + "…"
    }

    fun formatUtcIso8601(epochMs: Long): String {
        val formatter = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
        formatter.timeZone = TimeZone.getTimeZone("UTC")
        return formatter.format(Date(epochMs))
    }
}
