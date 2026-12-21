package br.com.guimaraesdona.companion

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.widget.RemoteViews

/**
 * Widget de tela inicial do Command para acionar Wake-on-LAN, captura de tela e rotina
 * em 1 toque sem precisar abrir a interface completa do Flutter.
 */
class CommandWidgetProvider : AppWidgetProvider() {
    companion object {
        const val ACTION_WIDGET_WAKE_ON_LAN =
            "br.com.guimaraesdona.companion.ACTION_WIDGET_WAKE_ON_LAN"
        const val ACTION_WIDGET_CAPTURE_SCREEN =
            "br.com.guimaraesdona.companion.ACTION_WIDGET_CAPTURE_SCREEN"
        const val ACTION_WIDGET_WORK_MODE =
            "br.com.guimaraesdona.companion.ACTION_WIDGET_WORK_MODE"

        private const val WIDGET_PREFS = "command_widget_prefs"
        private const val FLUTTER_PREFS = "FlutterSharedPreferences"
        private const val KEY_BOUND_ROUTINE_ID = "bound_routine_id"
        private const val KEY_BOUND_ROUTINE_NAME = "bound_routine_name"
        private const val KEY_BOUND_REQUIRES_CONFIRMATION =
            "bound_routine_requires_confirmation"
        private const val KEY_PIN_GUARD_ENABLED = "pin_guard_enabled"

        private const val FOREGROUND_HANDOFF_CHANNEL_ID =
            "command_widget_foreground_handoff"
        private const val FOREGROUND_HANDOFF_NOTIFICATION_ID = 4101
        private const val FOREGROUND_HANDOFF_REQUEST_CODE = 104

        private const val ERROR_ROUTINE_UNBOUND = "routine_unbound"
        private const val ERROR_PIN_GUARD_ENABLED = "pin_guard_enabled"
        private const val ERROR_ROUTINE_NOT_FOUND = "routine_not_found"
        private const val ERROR_CONFIRMATION_REQUIRED = "confirmation_required"

        fun saveRoutineBinding(
            context: Context,
            routineId: String?,
            routineName: String?,
            requiresConfirmation: Boolean,
            pinGuardEnabled: Boolean,
        ) {
            val prefs = context.getSharedPreferences(WIDGET_PREFS, Context.MODE_PRIVATE)
            prefs.edit().apply {
                if (routineId.isNullOrBlank()) {
                    remove(KEY_BOUND_ROUTINE_ID)
                    remove(KEY_BOUND_ROUTINE_NAME)
                    putBoolean(KEY_BOUND_REQUIRES_CONFIRMATION, true)
                } else {
                    putString(KEY_BOUND_ROUTINE_ID, routineId.trim())
                    putString(
                        KEY_BOUND_ROUTINE_NAME,
                        routineName?.trim().orEmpty().ifEmpty { routineId.trim() },
                    )
                    putBoolean(KEY_BOUND_REQUIRES_CONFIRMATION, requiresConfirmation)
                }
                putBoolean(KEY_PIN_GUARD_ENABLED, pinGuardEnabled)
            }.apply()
        }

        private fun isPinGuardActive(context: Context): Boolean {
            val widgetPrefs = context.getSharedPreferences(WIDGET_PREFS, Context.MODE_PRIVATE)
            if (widgetPrefs.getBoolean(KEY_PIN_GUARD_ENABLED, false)) {
                return true
            }
            val flutterPrefs = context.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE)
            return flutterPrefs.getBoolean("flutter.biometric_guard_enabled", false)
        }

        private fun workModeShortcutUri(routineId: String?): Uri {
            val builder = Uri.parse("command://shortcut/work_mode").buildUpon()
            if (!routineId.isNullOrBlank()) {
                builder.appendQueryParameter("routineId", routineId.trim())
            }
            return builder.build()
        }

        private fun actionKeyForIntent(intentAction: String?): String? = when (intentAction) {
            ACTION_WIDGET_WAKE_ON_LAN -> "wake_on_lan"
            ACTION_WIDGET_CAPTURE_SCREEN -> "capture_screen"
            ACTION_WIDGET_WORK_MODE -> "work_mode"
            else -> null
        }

        fun updateWidgets(context: Context, statusMessage: String? = null) {
            val manager = AppWidgetManager.getInstance(context)
            val component = ComponentName(context, CommandWidgetProvider::class.java)
            val ids = manager.getAppWidgetIds(component)
            if (ids.isEmpty()) return
            for (appWidgetId in ids) {
                manager.updateAppWidget(
                    appWidgetId,
                    buildRemoteViews(context, statusMessage),
                )
            }
        }

        private fun buildRemoteViews(context: Context, statusMessage: String?): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.command_widget)
            val widgetPrefs = context.getSharedPreferences(WIDGET_PREFS, Context.MODE_PRIVATE)
            val boundRoutineId = widgetPrefs.getString(KEY_BOUND_ROUTINE_ID, null)
            val boundRoutineName = widgetPrefs.getString(KEY_BOUND_ROUTINE_NAME, null)
            val requiresConfirmation =
                widgetPrefs.getBoolean(KEY_BOUND_REQUIRES_CONFIRMATION, true)
            val pinGuardActive = isPinGuardActive(context)

            val defaultStatus = if (!boundRoutineName.isNullOrBlank()) {
                context.getString(R.string.widget_status_bound_routine, boundRoutineName)
            } else {
                context.getString(R.string.widget_status_ready)
            }
            views.setTextViewText(
                R.id.widget_status,
                statusMessage ?: defaultStatus,
            )

            // Tocar no cabeçalho abre o app na aba Status.
            val openAppIntent = Intent(context, MainActivity::class.java).apply {
                action = Intent.ACTION_VIEW
                data = Uri.parse("command://shortcut/status_pc")
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val openAppPendingIntent = PendingIntent.getActivity(
                context,
                100,
                openAppIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_header, openAppPendingIntent)

            views.setOnClickPendingIntent(
                R.id.widget_btn_wol,
                broadcastPendingIntent(context, ACTION_WIDGET_WAKE_ON_LAN, 101),
            )
            views.setOnClickPendingIntent(
                R.id.widget_btn_capture,
                broadcastPendingIntent(context, ACTION_WIDGET_CAPTURE_SCREEN, 102),
            )

            // Sempre roteia para o app em primeiro plano quando não há rotina vinculada,
            // quando o PIN está ativo ou quando a rotina exige confirmação explícita.
            val routinePendingIntent =
                if (boundRoutineId.isNullOrBlank() || pinGuardActive || requiresConfirmation) {
                    val routineIntent = Intent(context, MainActivity::class.java).apply {
                        action = Intent.ACTION_VIEW
                        data = workModeShortcutUri(boundRoutineId)
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                    }
                    PendingIntent.getActivity(
                        context,
                        103,
                        routineIntent,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    )
                } else {
                    broadcastPendingIntent(context, ACTION_WIDGET_WORK_MODE, 103)
                }
            views.setOnClickPendingIntent(R.id.widget_btn_routine, routinePendingIntent)
            return views
        }

        private fun broadcastPendingIntent(
            context: Context,
            action: String,
            requestCode: Int,
        ): PendingIntent {
            val intent = Intent(context, CommandWidgetProvider::class.java).apply {
                this.action = action
            }
            return PendingIntent.getBroadcast(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        private fun syncRuntimeDriftPreferences(
            context: Context,
            result: BackgroundFlutterBridge.ActionResult,
        ) {
            val prefs = context.getSharedPreferences(WIDGET_PREFS, Context.MODE_PRIVATE)
            prefs.edit().apply {
                when (result.errorCode) {
                    ERROR_ROUTINE_UNBOUND, ERROR_ROUTINE_NOT_FOUND -> {
                        remove(KEY_BOUND_ROUTINE_ID)
                        remove(KEY_BOUND_ROUTINE_NAME)
                        putBoolean(KEY_BOUND_REQUIRES_CONFIRMATION, true)
                    }
                    ERROR_PIN_GUARD_ENABLED -> {
                        putBoolean(KEY_PIN_GUARD_ENABLED, true)
                    }
                    ERROR_CONFIRMATION_REQUIRED -> {
                        putBoolean(KEY_BOUND_REQUIRES_CONFIRMATION, true)
                    }
                    else -> {
                        if (result.routineId.isNullOrBlank()) {
                            remove(KEY_BOUND_ROUTINE_ID)
                            remove(KEY_BOUND_ROUTINE_NAME)
                        }
                        putBoolean(KEY_BOUND_REQUIRES_CONFIRMATION, true)
                    }
                }
            }.apply()
        }

        private fun resolveForegroundUri(result: BackgroundFlutterBridge.ActionResult): Uri {
            val launchUri = result.launchUri?.trim()
            if (!launchUri.isNullOrEmpty()) {
                val parsed = Uri.parse(launchUri)
                if (parsed.scheme.equals("command", ignoreCase = true)) {
                    return parsed
                }
            }
            return workModeShortcutUri(result.routineId)
        }

        private fun postForegroundHandoffNotification(
            context: Context,
            result: BackgroundFlutterBridge.ActionResult,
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
                    FOREGROUND_HANDOFF_CHANNEL_ID,
                    context.getString(R.string.widget_handoff_channel_name),
                    NotificationManager.IMPORTANCE_HIGH,
                ).apply {
                    description = context.getString(R.string.widget_handoff_channel_description)
                }
                notificationManager.createNotificationChannel(channel)
            }

            val foregroundIntent = Intent(context, MainActivity::class.java).apply {
                action = Intent.ACTION_VIEW
                data = resolveForegroundUri(result)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val contentPendingIntent = PendingIntent.getActivity(
                context,
                FOREGROUND_HANDOFF_REQUEST_CODE,
                foregroundIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val title = context.getString(R.string.widget_handoff_notification_title)
            val body = result.message.ifBlank { context.getString(R.string.widget_status_ready) }

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, FOREGROUND_HANDOFF_CHANNEL_ID)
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
                notificationManager.notify(FOREGROUND_HANDOFF_NOTIFICATION_ID, notification)
            } catch (_: SecurityException) {
                // Permissão de notificação negada ou revogada em runtime; o botão do widget
                // já foi revinculado para PendingIntent.getActivity.
            }
        }
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        updateWidgets(context)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        val actionKey = actionKeyForIntent(intent.action) ?: return
        val pendingResult = goAsync()
        updateWidgets(context, context.getString(R.string.qs_tile_subtitle_running))
        BackgroundFlutterBridge.executeAction(
            context = context,
            action = actionKey,
            showToast = false,
            suppressForegroundNotification = true,
        ) { result ->
            val needsWorkModeForeground =
                result.requiresForeground && actionKey == "work_mode"
            if (needsWorkModeForeground) {
                syncRuntimeDriftPreferences(context, result)
            }
            updateWidgets(context, result.message)
            if (needsWorkModeForeground) {
                postForegroundHandoffNotification(context, result)
            }
            pendingResult.finish()
        }
    }
}
