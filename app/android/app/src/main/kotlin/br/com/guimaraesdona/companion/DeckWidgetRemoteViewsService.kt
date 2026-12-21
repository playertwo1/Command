package br.com.guimaraesdona.companion

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.widget.RemoteViews
import android.widget.RemoteViewsService

/**
 * RemoteViewsService que alimenta a grade rolável de botões de cada instância do
 * Command Deck widget com base no catálogo sincronizado em DeckCatalogStore.
 */
class DeckWidgetRemoteViewsService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory {
        val appWidgetId = intent.getIntExtra(
            AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID,
        )
        return DeckWidgetRemoteViewsFactory(applicationContext, appWidgetId)
    }
}

private class DeckWidgetRemoteViewsFactory(
    private val context: Context,
    private val appWidgetId: Int,
) : RemoteViewsService.RemoteViewsFactory {

    private var profileId: String = ""
    private var buttons: List<DeckCatalogStore.DeckButtonMeta> = emptyList()

    override fun onCreate() {
        reloadData()
    }

    override fun onDataSetChanged() {
        reloadData()
    }

    private fun reloadData() {
        val (profile, resolvedButtons) = DeckCatalogStore.resolveButtonsForWidget(
            context,
            appWidgetId,
        )
        profileId = profile?.id.orEmpty()
        buttons = resolvedButtons
    }

    override fun onDestroy() {
        buttons = emptyList()
    }

    override fun getCount(): Int = buttons.size

    override fun getViewAt(position: Int): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.deck_widget_item)
        if (position !in buttons.indices) return views

        val button = buttons[position]
        val isActive = button.toggle &&
            profileId.isNotEmpty() &&
            DeckCatalogStore.isToggleActive(context, profileId, button.id)

        val displayLabel = if (isActive && !button.activeLabel.isNullOrBlank()) {
            button.activeLabel
        } else {
            button.label
        }
        val iconName = if (isActive && !button.activeIconName.isNullOrBlank()) {
            button.activeIconName
        } else {
            button.iconName
        }

        views.setInt(
            R.id.deck_widget_item_root,
            "setBackgroundResource",
            if (isActive) R.drawable.deck_widget_tile_active_bg else R.drawable.deck_widget_tile_bg,
        )
        views.setImageViewResource(
            R.id.deck_widget_item_icon,
            DeckIconMapper.resolveDrawable(iconName),
        )
        views.setInt(
            R.id.deck_widget_item_icon,
            "setColorFilter",
            if (isActive) Color.parseColor("#FFCEBDFF") else Color.parseColor("#FFCAC4D4"),
        )
        views.setTextViewText(R.id.deck_widget_item_label, displayLabel)

        val fillInIntent = Intent().apply {
            putExtra(DeckWidgetProvider.EXTRA_PROFILE_ID, profileId)
            putExtra(DeckWidgetProvider.EXTRA_BUTTON_ID, button.id)
            putExtra(DeckWidgetProvider.EXTRA_IS_TOGGLE, button.toggle)
            putExtra(DeckWidgetProvider.EXTRA_APP_WIDGET_ID, appWidgetId)
        }
        views.setOnClickFillInIntent(R.id.deck_widget_item_root, fillInIntent)

        return views
    }

    override fun getLoadingView(): RemoteViews? = null

    override fun getViewTypeCount(): Int = 1

    override fun getItemId(position: Int): Long {
        if (position !in buttons.indices) return position.toLong()
        return buttons[position].id.hashCode().toLong()
    }

    override fun hasStableIds(): Boolean = true
}
