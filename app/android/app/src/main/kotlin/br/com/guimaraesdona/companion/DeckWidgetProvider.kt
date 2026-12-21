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
 * Widget configurável e redimensionável do Command Deck para tela inicial.
 * Exibe uma grade rolável de botões de um perfil sincronizado (ou subconjunto escolhido)
 * e executa cada toque em segundo plano via BackgroundFlutterBridge.
 */
class DeckWidgetProvider : AppWidgetProvider() {
    companion object {
        const val ACTION_DECK_BUTTON_CLICK =
            "br.com.guimaraesdona.companion.ACTION_DECK_BUTTON_CLICK"
        const val EXTRA_PROFILE_ID = "extra_deck_profile_id"
        const val EXTRA_BUTTON_ID = "extra_deck_button_id"
        const val EXTRA_IS_TOGGLE = "extra_deck_is_toggle"
        const val EXTRA_APP_WIDGET_ID = AppWidgetManager.EXTRA_APPWIDGET_ID

        private const val FOREGROUND_HANDOFF_CHANNEL_ID =
            "command_widget_foreground_handoff"
        private const val FOREGROUND_HANDOFF_NOTIFICATION_ID = 4102
        private const val FOREGROUND_HANDOFF_REQUEST_CODE = 304

        fun updateAllWidgets(context: Context, statusMessage: String? = null) {
            val manager = AppWidgetManager.getInstance(context)
            val component = ComponentName(context, DeckWidgetProvider::class.java)
            val ids = manager.getAppWidgetIds(component)
            if (ids.isEmpty()) return
            for (appWidgetId in ids) {
                updateWidget(context, appWidgetId, statusMessage, notifyCollection = true)
            }
        }

        fun updateWidget(
            context: Context,
            appWidgetId: Int,
            statusMessage: String? = null,
            notifyCollection: Boolean = true,
        ) {
            val manager = AppWidgetManager.getInstance(context)
            val views = buildRemoteViews(context, appWidgetId, statusMessage)
            manager.updateAppWidget(appWidgetId, views)
            if (notifyCollection) {
                manager.notifyAppWidgetViewDataChanged(appWidgetId, R.id.deck_widget_grid)
            }
        }

        private fun buildRemoteViews(
            context: Context,
            appWidgetId: Int,
            statusMessage: String?,
        ): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.deck_widget)
            val catalog = DeckCatalogStore.loadCatalog(context)
            val (profile, _) = DeckCatalogStore.resolveButtonsForWidget(context, appWidgetId)

            val profileBadgeText = profile?.name ?: context.getString(R.string.deck_widget_no_profile)
            views.setTextViewText(R.id.deck_widget_profile_badge, profileBadgeText)

            val defaultStatus = if (!catalog.pcName.isNullOrBlank()) {
                context.getString(R.string.deck_widget_status_pc_ready, catalog.pcName)
            } else {
                context.getString(R.string.deck_widget_status_ready)
            }
            views.setTextViewText(R.id.deck_widget_status, statusMessage ?: defaultStatus)

            // Tocar no ícone/título abre o app no Deck.
            val openAppIntent = Intent(context, MainActivity::class.java).apply {
                action = Intent.ACTION_VIEW
                data = Uri.parse("command://shortcut/deck_button")
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val openAppPendingIntent = PendingIntent.getActivity(
                context,
                300 + appWidgetId,
                openAppIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.deck_widget_app_icon, openAppPendingIntent)
            views.setOnClickPendingIntent(R.id.deck_widget_title, openAppPendingIntent)

            // Botão de engrenagem abre a configuração desta instância do widget.
            val configureIntent = Intent(context, DeckWidgetConfigActivity::class.java).apply {
                action = AppWidgetManager.ACTION_APPWIDGET_CONFIGURE
                putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId)
                data = Uri.parse("command://deck_widget_config/$appWidgetId")
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            }
            val configurePendingIntent = PendingIntent.getActivity(
                context,
                400 + appWidgetId,
                configureIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.deck_widget_configure_btn, configurePendingIntent)
            views.setOnClickPendingIntent(R.id.deck_widget_empty, configurePendingIntent)

            // RemoteViewsService para popular a grade rolável de botões do perfil escolhido.
            val serviceIntent = Intent(context, DeckWidgetRemoteViewsService::class.java).apply {
                putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId)
                data = Uri.parse("command://deck_widget/$appWidgetId")
            }
            @Suppress("DEPRECATION")
            views.setRemoteAdapter(R.id.deck_widget_grid, serviceIntent)
            views.setEmptyView(R.id.deck_widget_grid, R.id.deck_widget_empty)

            // Template de clique para cada célula da grade (requer FLAG_MUTABLE em Android 12+
            // para mesclar o fillInIntent com profileId e buttonId).
            val clickTemplateIntent = Intent(context, DeckWidgetProvider::class.java).apply {
                action = ACTION_DECK_BUTTON_CLICK
                putExtra(EXTRA_APP_WIDGET_ID, appWidgetId)
            }
            val templateFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    PendingIntent.FLAG_MUTABLE
                } else {
                    0
                }
            val clickTemplatePendingIntent = PendingIntent.getBroadcast(
                context,
                500 + appWidgetId,
                clickTemplateIntent,
                templateFlags,
            )
            views.setPendingIntentTemplate(R.id.deck_widget_grid, clickTemplatePendingIntent)

            return views
        }

        internal fun postForegroundHandoffNotification(
            context: Context,
            result: BackgroundFlutterBridge.ActionResult,
            fallbackProfileId: String?,
            fallbackButtonId: String?,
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

            val uri = resolveForegroundUri(result, fallbackProfileId, fallbackButtonId)
            val foregroundIntent = Intent(context, MainActivity::class.java).apply {
                action = Intent.ACTION_VIEW
                data = uri
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val contentPendingIntent = PendingIntent.getActivity(
                context,
                FOREGROUND_HANDOFF_REQUEST_CODE,
                foregroundIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val title = context.getString(R.string.widget_handoff_notification_title)
            val body = result.message.ifBlank { context.getString(R.string.deck_widget_status_ready) }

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
                // Permissão de notificação negada ou revogada em runtime.
            }
        }

        private fun resolveForegroundUri(
            result: BackgroundFlutterBridge.ActionResult,
            fallbackProfileId: String?,
            fallbackButtonId: String?,
        ): Uri {
            val launchUri = result.launchUri?.trim()
            if (!launchUri.isNullOrEmpty()) {
                val parsed = Uri.parse(launchUri)
                if (parsed.scheme.equals("command", ignoreCase = true)) {
                    return parsed
                }
            }
            if (!fallbackProfileId.isNullOrBlank() && !fallbackButtonId.isNullOrBlank()) {
                return DeckCatalogStore.deckButtonShortcutUri(fallbackProfileId, fallbackButtonId)
            }
            return Uri.parse("command://shortcut/deck_button")
        }
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (appWidgetId in appWidgetIds) {
            updateWidget(context, appWidgetId, notifyCollection = true)
        }
    }

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        super.onDeleted(context, appWidgetIds)
        for (appWidgetId in appWidgetIds) {
            DeckCatalogStore.deleteWidgetConfig(context, appWidgetId)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action != ACTION_DECK_BUTTON_CLICK) return

        val profileId = intent.getStringExtra(EXTRA_PROFILE_ID)?.trim()
        val buttonId = intent.getStringExtra(EXTRA_BUTTON_ID)?.trim()
        val isToggle = intent.getBooleanExtra(EXTRA_IS_TOGGLE, false)
        val appWidgetId = intent.getIntExtra(
            EXTRA_APP_WIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID,
        )
        if (profileId.isNullOrEmpty() || buttonId.isNullOrEmpty()) return

        val pendingResult = goAsync()
        if (appWidgetId != AppWidgetManager.INVALID_APPWIDGET_ID) {
            updateWidget(
                context,
                appWidgetId,
                statusMessage = context.getString(R.string.qs_tile_subtitle_running),
                notifyCollection = false,
            )
        }

        BackgroundFlutterBridge.executeAction(
            context = context,
            action = "deck_button",
            profileId = profileId,
            buttonId = buttonId,
            showToast = false,
            suppressForegroundNotification = true,
        ) { result ->
            val toggled = result.ok && isToggle
            if (toggled) {
                DeckCatalogStore.toggleLocalState(context, profileId, buttonId)
            }
            if (appWidgetId != AppWidgetManager.INVALID_APPWIDGET_ID) {
                updateWidget(
                    context,
                    appWidgetId,
                    statusMessage = result.message,
                    notifyCollection = toggled,
                )
            } else {
                updateAllWidgets(context, statusMessage = result.message)
            }
            if (result.requiresForeground) {
                postForegroundHandoffNotification(context, result, profileId, buttonId)
            }
            pendingResult.finish()
        }
    }
}
