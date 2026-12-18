package br.com.guimaraesdona.companion

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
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
            views.setTextViewText(
                R.id.widget_status,
                statusMessage ?: context.getString(R.string.widget_status_ready),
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
            views.setOnClickPendingIntent(
                R.id.widget_btn_routine,
                broadcastPendingIntent(context, ACTION_WIDGET_WORK_MODE, 103),
            )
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
        ) { result ->
            updateWidgets(context, result.message)
            pendingResult.finish()
        }
    }
}
