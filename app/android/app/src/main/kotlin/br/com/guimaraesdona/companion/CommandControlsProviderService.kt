package br.com.guimaraesdona.companion

import android.app.PendingIntent
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.service.controls.Control
import android.service.controls.ControlsProviderService
import android.service.controls.DeviceTypes
import android.service.controls.actions.BooleanAction
import android.service.controls.actions.ControlAction
import android.service.controls.templates.ControlButton
import android.service.controls.templates.StatelessTemplate
import android.service.controls.templates.ToggleTemplate
import androidx.annotation.RequiresApi
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Flow
import java.util.function.Consumer

/**
 * Expõe os botões salvos do Stream Deck no painel Android Device Controls (Android 11+ / API 30+),
 * roteando cada toque em segundo plano via BackgroundFlutterBridge.
 */
@RequiresApi(Build.VERSION_CODES.R)
class CommandControlsProviderService : ControlsProviderService() {

    private val activeSubscribers = CopyOnWriteArrayList<Flow.Subscriber<in Control>>()

    override fun createPublisherForAllAvailable(): Flow.Publisher<Control> {
        val catalog = DeckCatalogStore.loadCatalog(applicationContext)
        val controls = catalog.allButtons().map { (profile, button) ->
            buildStatelessControl(catalog.pcName, profile, button)
        }
        return Flow.Publisher { subscriber ->
            subscriber.onSubscribe(object : Flow.Subscription {
                private var cancelled = false

                override fun request(n: Long) {
                    if (cancelled || n <= 0) return
                    for (control in controls) {
                        if (cancelled) return
                        subscriber.onNext(control)
                    }
                    if (!cancelled) {
                        subscriber.onComplete()
                    }
                }

                override fun cancel() {
                    cancelled = true
                }
            })
        }
    }

    override fun createPublisherFor(controlIds: MutableList<String>): Flow.Publisher<Control> {
        val requestedIds = controlIds.toList()
        return Flow.Publisher { subscriber ->
            activeSubscribers.add(subscriber)
            subscriber.onSubscribe(object : Flow.Subscription {
                private var emittedInitial = false

                override fun request(n: Long) {
                    if (emittedInitial || n <= 0) return
                    emittedInitial = true
                    val catalog = DeckCatalogStore.loadCatalog(applicationContext)
                    for (controlId in requestedIds) {
                        subscriber.onNext(buildStatefulControlForId(catalog, controlId))
                    }
                }

                override fun cancel() {
                    activeSubscribers.remove(subscriber)
                }
            })
        }
    }

    override fun performControlAction(
        controlId: String,
        action: ControlAction,
        consumer: Consumer<Int>,
    ) {
        val decoded = DeckCatalogStore.decodeControlId(controlId)
        val catalog = DeckCatalogStore.loadCatalog(applicationContext)
        val match = decoded?.let { (pId, bId) -> catalog.findButton(pId, bId) }
        if (decoded == null || match == null) {
            emitControlUpdate(buildNotFoundControl(controlId, catalog.pcName))
            consumer.accept(ControlAction.RESPONSE_FAIL)
            return
        }

        val (profile, button) = match
        BackgroundFlutterBridge.executeAction(
            context = applicationContext,
            action = "deck_button",
            profileId = profile.id,
            buttonId = button.id,
            showToast = false,
            suppressForegroundNotification = false,
        ) { result ->
            if (result.ok) {
                if (button.toggle) {
                    val newState = if (action is BooleanAction) {
                        action.newState
                    } else {
                        !DeckCatalogStore.isToggleActive(applicationContext, profile.id, button.id)
                    }
                    DeckCatalogStore.setToggleActive(applicationContext, profile.id, button.id, newState)
                    DeckWidgetProvider.updateAllWidgets(applicationContext)
                }
                emitControlUpdate(
                    buildStatefulControl(
                        pcName = catalog.pcName,
                        profile = profile,
                        button = button,
                        statusOverride = null,
                    ),
                )
                consumer.accept(ControlAction.RESPONSE_OK)
            } else {
                val statusText = if (result.requiresForeground) {
                    DeckWidgetProvider.postForegroundHandoffNotification(
                        applicationContext,
                        result,
                        profile.id,
                        button.id,
                    )
                    getString(R.string.device_controls_status_confirm)
                } else {
                    result.message.ifBlank { getString(R.string.bg_action_failed) }
                }
                emitControlUpdate(
                    buildStatefulControl(
                        pcName = catalog.pcName,
                        profile = profile,
                        button = button,
                        statusOverride = statusText,
                    ),
                )
                consumer.accept(ControlAction.RESPONSE_FAIL)
            }
        }
    }

    private fun emitControlUpdate(control: Control) {
        for (subscriber in activeSubscribers) {
            try {
                subscriber.onNext(control)
            } catch (_: Exception) {
                activeSubscribers.remove(subscriber)
            }
        }
    }

    private fun buildStatelessControl(
        pcName: String?,
        profile: DeckCatalogStore.DeckProfileMeta,
        button: DeckCatalogStore.DeckButtonMeta,
    ): Control {
        val controlId = DeckCatalogStore.encodeControlId(profile.id, button.id)
        return Control.StatelessBuilder(
            controlId,
            pendingIntentForButton(profile.id, button.id, controlId.hashCode()),
        )
            .setTitle(button.label)
            .setSubtitle(profile.name)
            .setStructure(pcName ?: getString(R.string.app_name))
            .setDeviceType(deviceTypeForButton(button))
            .setCustomIcon(Icon.createWithResource(this, DeckIconMapper.resolveDrawable(button.iconName)))
            .build()
    }

    private fun buildStatefulControlForId(
        catalog: DeckCatalogStore.DeckCatalog,
        controlId: String,
    ): Control {
        val decoded = DeckCatalogStore.decodeControlId(controlId)
        val match = decoded?.let { (pId, bId) -> catalog.findButton(pId, bId) }
        if (match == null) {
            return buildNotFoundControl(controlId, catalog.pcName)
        }
        return buildStatefulControl(catalog.pcName, match.first, match.second, statusOverride = null)
    }

    private fun buildStatefulControl(
        pcName: String?,
        profile: DeckCatalogStore.DeckProfileMeta,
        button: DeckCatalogStore.DeckButtonMeta,
        statusOverride: String?,
    ): Control {
        val controlId = DeckCatalogStore.encodeControlId(profile.id, button.id)
        val isActive = button.toggle &&
            DeckCatalogStore.isToggleActive(applicationContext, profile.id, button.id)
        val template = if (button.toggle) {
            ToggleTemplate(
                controlId,
                ControlButton(isActive, button.label),
            )
        } else {
            StatelessTemplate(controlId)
        }
        val statusText = statusOverride ?: if (button.toggle) {
            if (isActive) {
                button.activeLabel ?: getString(R.string.device_controls_status_on)
            } else {
                getString(R.string.device_controls_status_off)
            }
        } else {
            getString(R.string.device_controls_status_ready)
        }
        val iconName = if (isActive && !button.activeIconName.isNullOrBlank()) {
            button.activeIconName
        } else {
            button.iconName
        }
        return Control.StatefulBuilder(
            controlId,
            pendingIntentForButton(profile.id, button.id, controlId.hashCode()),
        )
            .setTitle(button.label)
            .setSubtitle(profile.name)
            .setStructure(pcName ?: getString(R.string.app_name))
            .setDeviceType(deviceTypeForButton(button))
            .setStatus(Control.STATUS_OK)
            .setStatusText(statusText)
            .setControlTemplate(template)
            .setCustomIcon(Icon.createWithResource(this, DeckIconMapper.resolveDrawable(iconName)))
            .build()
    }

    private fun buildNotFoundControl(controlId: String, pcName: String?): Control =
        Control.StatefulBuilder(
            controlId,
            pendingIntentForRoot(controlId.hashCode()),
        )
            .setTitle(getString(R.string.deck_widget_title))
            .setSubtitle(getString(R.string.device_controls_status_not_found))
            .setStructure(pcName ?: getString(R.string.app_name))
            .setDeviceType(DeviceTypes.TYPE_ROUTINE)
            .setStatus(Control.STATUS_NOT_FOUND)
            .setStatusText(getString(R.string.device_controls_status_not_found))
            .build()

    private fun deviceTypeForButton(button: DeckCatalogStore.DeckButtonMeta): Int =
        if (button.toggle) DeviceTypes.TYPE_GENERIC_ON_OFF else DeviceTypes.TYPE_ROUTINE

    private fun pendingIntentForButton(
        profileId: String,
        buttonId: String,
        requestCode: Int,
    ): PendingIntent {
        val intent = Intent(this, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            data = DeckCatalogStore.deckButtonShortcutUri(profileId, buttonId)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun pendingIntentForRoot(requestCode: Int): PendingIntent {
        val intent = Intent(this, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            data = android.net.Uri.parse("command://shortcut/deck_button")
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
