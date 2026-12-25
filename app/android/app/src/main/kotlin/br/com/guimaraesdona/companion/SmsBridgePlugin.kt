package br.com.guimaraesdona.companion

import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.ContactsContract
import android.provider.Telephony
import android.telephony.SmsManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Ponte Android sob demanda para leitura e envio de SMS quando explicitamente habilitada
 * pelo usuário. Não armazena mensagens em disco e não registra corpos/números em logs.
 */
class SmsBridgePlugin(
    private val context: Context,
    messenger: BinaryMessenger,
    private val onRequestSmsPermissions: ((Boolean) -> Unit) -> Unit,
) : MethodChannel.MethodCallHandler {
    private companion object {
        const val CHANNEL = "command/sms_bridge"
    }

    private val channel = MethodChannel(messenger, CHANNEL)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isEnabled" -> result.success(SmsBridgeConfigStore.isEnabled(context))
            "setEnabled" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                SmsBridgeConfigStore.setEnabled(context, enabled)
                result.success(enabled)
            }
            "hasPermissions" -> result.success(SmsBridgeConfigStore.hasRequiredSmsPermissions(context))
            "requestPermissions" -> {
                if (SmsBridgeConfigStore.hasRequiredSmsPermissions(context)) {
                    result.success(true)
                } else {
                    onRequestSmsPermissions { granted ->
                        mainHandler.post { result.success(granted) }
                    }
                }
            }
            "listThreads" -> {
                if (!SmsBridgeConfigStore.isEnabled(context) || !SmsBridgeConfigStore.hasReadSmsPermission(context)) {
                    result.error("SMS_BRIDGE_DISABLED", "Ponte SMS desativada ou sem permissão.", null)
                    return
                }
                val limit = (call.argument<Int>("limit") ?: 30).coerceIn(1, 100)
                worker.execute {
                    try {
                        val threads = queryThreads(limit)
                        mainHandler.post { result.success(threads) }
                    } catch (e: Exception) {
                        mainHandler.post { result.error("SMS_QUERY_FAILED", e.message ?: "Falha ao listar conversas", null) }
                    }
                }
            }
            "getMessages" -> {
                if (!SmsBridgeConfigStore.isEnabled(context) || !SmsBridgeConfigStore.hasReadSmsPermission(context)) {
                    result.error("SMS_BRIDGE_DISABLED", "Ponte SMS desativada ou sem permissão.", null)
                    return
                }
                val threadId = call.argument<String>("threadId")?.trim().orEmpty()
                val limit = (call.argument<Int>("limit") ?: 50).coerceIn(1, 200)
                if (threadId.isEmpty()) {
                    result.error("INVALID_THREAD", "threadId obrigatório.", null)
                    return
                }
                worker.execute {
                    try {
                        val messages = queryMessages(threadId, limit)
                        mainHandler.post { result.success(messages) }
                    } catch (e: Exception) {
                        mainHandler.post { result.error("SMS_QUERY_FAILED", e.message ?: "Falha ao ler mensagens", null) }
                    }
                }
            }
            "sendSms" -> {
                if (!SmsBridgeConfigStore.isEnabled(context) || !SmsBridgeConfigStore.hasSendSmsPermission(context)) {
                    result.error("SMS_BRIDGE_DISABLED", "Ponte SMS desativada ou sem permissão.", null)
                    return
                }
                val address = call.argument<String>("address")?.trim().orEmpty()
                val body = call.argument<String>("body")?.trim().orEmpty()
                if (address.isEmpty() || body.isEmpty()) {
                    result.error("INVALID_SMS", "Destinatário e mensagem são obrigatórios.", null)
                    return
                }
                worker.execute {
                    try {
                        sendMultipartSms(address, body)
                        val payload = mapOf(
                            "sent" to true,
                            "address" to address,
                            "timestampMs" to System.currentTimeMillis(),
                        )
                        mainHandler.post { result.success(payload) }
                    } catch (e: Exception) {
                        mainHandler.post { result.error("SMS_SEND_FAILED", e.message ?: "Falha ao enviar SMS", null) }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun queryThreads(limit: Int): List<Map<String, Any?>> {
        val byThread = LinkedHashMap<String, Map<String, Any?>>()
        val projection = arrayOf(
            Telephony.Sms.THREAD_ID,
            Telephony.Sms.ADDRESS,
            Telephony.Sms.BODY,
            Telephony.Sms.DATE,
            Telephony.Sms.READ,
        )
        val cursor = context.contentResolver.query(
            Telephony.Sms.CONTENT_URI,
            projection,
            null,
            null,
            "${Telephony.Sms.DATE} DESC",
        ) ?: return emptyList()

        cursor.use { c ->
            val threadCol = c.getColumnIndex(Telephony.Sms.THREAD_ID)
            val addrCol = c.getColumnIndex(Telephony.Sms.ADDRESS)
            val bodyCol = c.getColumnIndex(Telephony.Sms.BODY)
            val dateCol = c.getColumnIndex(Telephony.Sms.DATE)
            val readCol = c.getColumnIndex(Telephony.Sms.READ)

            while (c.moveToNext() && byThread.size < limit) {
                val threadId = if (threadCol >= 0) c.getString(threadCol) else null
                if (threadId.isNullOrBlank() || byThread.containsKey(threadId)) continue
                val address = if (addrCol >= 0) c.getString(addrCol).orEmpty() else ""
                val body = if (bodyCol >= 0) c.getString(bodyCol).orEmpty() else ""
                val dateMs = if (dateCol >= 0) c.getLong(dateCol) else 0L
                val unread = if (readCol >= 0 && c.getInt(readCol) == 0) 1 else 0
                val contactName = resolveContactName(address)
                byThread[threadId] = mapOf(
                    "threadId" to threadId,
                    "address" to address,
                    "contactName" to contactName,
                    "snippet" to body.take(140),
                    "timestampMs" to dateMs,
                    "unreadCount" to unread,
                )
            }
        }
        return byThread.values.toList()
    }

    private fun queryMessages(threadId: String, limit: Int): List<Map<String, Any?>> {
        val list = ArrayList<Map<String, Any?>>()
        val projection = arrayOf(
            Telephony.Sms._ID,
            Telephony.Sms.THREAD_ID,
            Telephony.Sms.ADDRESS,
            Telephony.Sms.BODY,
            Telephony.Sms.DATE,
            Telephony.Sms.TYPE,
        )
        val cursor = context.contentResolver.query(
            Telephony.Sms.CONTENT_URI,
            projection,
            "${Telephony.Sms.THREAD_ID} = ?",
            arrayOf(threadId),
            "${Telephony.Sms.DATE} DESC",
        ) ?: return emptyList()

        cursor.use { c ->
            val idCol = c.getColumnIndex(Telephony.Sms._ID)
            val addrCol = c.getColumnIndex(Telephony.Sms.ADDRESS)
            val bodyCol = c.getColumnIndex(Telephony.Sms.BODY)
            val dateCol = c.getColumnIndex(Telephony.Sms.DATE)
            val typeCol = c.getColumnIndex(Telephony.Sms.TYPE)

            while (c.moveToNext() && list.size < limit) {
                val id = if (idCol >= 0) c.getString(idCol).orEmpty() else ""
                val address = if (addrCol >= 0) c.getString(addrCol).orEmpty() else ""
                val body = if (bodyCol >= 0) c.getString(bodyCol).orEmpty() else ""
                val dateMs = if (dateCol >= 0) c.getLong(dateCol) else 0L
                val type = if (typeCol >= 0) c.getInt(typeCol) else Telephony.Sms.MESSAGE_TYPE_INBOX
                list.add(
                    mapOf(
                        "id" to id,
                        "threadId" to threadId,
                        "address" to address,
                        "body" to body,
                        "timestampMs" to dateMs,
                        "isIncoming" to (type == Telephony.Sms.MESSAGE_TYPE_INBOX),
                    ),
                )
            }
        }
        list.reverse()
        return list
    }

    private fun sendMultipartSms(address: String, body: String) {
        val manager = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            context.getSystemService(SmsManager::class.java)
        } else {
            @Suppress("DEPRECATION")
            SmsManager.getDefault()
        } ?: throw IllegalStateException("SmsManager indisponível.")

        val parts = manager.divideMessage(body)
        if (parts.size > 1) {
            manager.sendMultipartTextMessage(address, null, parts, null, null)
        } else {
            manager.sendTextMessage(address, null, body, null, null)
        }
    }

    private fun resolveContactName(phoneNumber: String): String? {
        if (phoneNumber.isBlank() || !SmsBridgeConfigStore.hasReadContactsPermission(context)) {
            return null
        }
        return try {
            val uri = Uri.withAppendedPath(
                ContactsContract.PhoneLookup.CONTENT_FILTER_URI,
                Uri.encode(phoneNumber),
            )
            context.contentResolver.query(
                uri,
                arrayOf(ContactsContract.PhoneLookup.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            }
        } catch (_: Exception) {
            null
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        worker.shutdown()
    }
}
