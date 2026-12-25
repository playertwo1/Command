package br.com.guimaraesdona.companion

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.annotation.StringRes

/**
 * Helper compartilhado para entrega de notificações de handoff em primeiro plano
 * acionadas por widgets de tela inicial e Android Device Controls.
 */
internal object WidgetForegroundHandoff {
    const val CHANNEL_ID = "command_widget_foreground_handoff"

    private const val COMMAND_SCHEME = "command"
    private const val DECK_NOTIFICATION_ID = 4102
    private const val DECK_REQUEST_CODE = 304
    private const val DECK_ROOT_SHORTCUT_URI = "command://shortcut/deck_button"

    fun resolveForegroundUri(
        result: BackgroundFlutterBridge.ActionResult,
        fallbackUri: () -> Uri,
    ): Uri = resolveForegroundUri(
        launchUri = result.launchUri,
        fallbackUri = fallbackUri,
        uriParser = Uri::parse,
    )

    internal fun <T> resolveForegroundUri(
        launchUri: String?,
        fallbackUri: () -> T,
        uriParser: (String) -> T,
    ): T {
        val trimmed = launchUri?.trim()
        if (!trimmed.isNullOrEmpty() && isCommandSchemeUri(trimmed)) {
            return uriParser(trimmed)
        }
        return fallbackUri()
    }

    internal fun isCommandSchemeUri(uri: String): Boolean {
        val colonIndex = uri.indexOf(':')
        if (colonIndex <= 0) return false
        return uri.substring(0, colonIndex).equals(COMMAND_SCHEME, ignoreCase = true)
    }

    internal fun resolveNotificationBody(
        message: String,
        fallbackBody: () -> String,
    ): String = message.ifBlank(fallbackBody)

    fun postNotification(
        context: Context,
        result: BackgroundFlutterBridge.ActionResult,
        notificationId: Int,
        requestCode: Int,
        @StringRes fallbackBodyResId: Int,
        fallbackUri: () -> Uri,
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }

        val notificationManager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                context.getString(R.string.widget_handoff_channel_name),
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = context.getString(R.string.widget_handoff_channel_description)
            }
            notificationManager.createNotificationChannel(channel)
        }

        val foregroundIntent = Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            data = resolveForegroundUri(result, fallbackUri)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentPendingIntent = PendingIntent.getActivity(
            context,
            requestCode,
            foregroundIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val title = context.getString(R.string.widget_handoff_notification_title)
        val body = resolveNotificationBody(result.message) {
            context.getString(fallbackBodyResId)
        }

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
                .setPriority(Notification.PRIORITY_HIGH)
                .setDefaults(Notification.DEFAULT_ALL)
        }

        val notification = builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setContentIntent(contentPendingIntent)
            .build()

        try {
            notificationManager.notify(notificationId, notification)
        } catch (_: SecurityException) {
            // Permissão de notificação negada ou revogada em runtime.
        }
    }

    fun postDeckNotification(
        context: Context,
        result: BackgroundFlutterBridge.ActionResult,
        fallbackProfileId: String?,
        fallbackButtonId: String?,
    ) {
        postNotification(
            context = context,
            result = result,
            notificationId = DECK_NOTIFICATION_ID,
            requestCode = DECK_REQUEST_CODE,
            fallbackBodyResId = R.string.deck_widget_status_ready,
            fallbackUri = {
                if (!fallbackProfileId.isNullOrBlank() && !fallbackButtonId.isNullOrBlank()) {
                    DeckCatalogStore.deckButtonShortcutUri(fallbackProfileId, fallbackButtonId)
                } else {
                    Uri.parse(DECK_ROOT_SHORTCUT_URI)
                }
            },
        )
    }
}
