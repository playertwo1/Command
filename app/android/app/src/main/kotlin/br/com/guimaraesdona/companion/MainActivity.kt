package br.com.guimaraesdona.companion

import android.Manifest
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.hardware.Sensor
import android.hardware.SensorManager
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import android.provider.Settings
import android.service.quicksettings.TileService
import android.system.Os
import android.system.OsConstants
import android.view.KeyEvent
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.IntentCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

class MainActivity : FlutterFragmentActivity() {
    private companion object {
        // Lote por leitura: limita a memória (1 MiB) e reduz as idas e voltas pelo canal da plataforma.
        const val MAX_READ = 1024 * 1024
        const val SHORTCUTS_CHANNEL = "command/android_shortcuts"
        const val PRESENTER_CONTROLS_CHANNEL = "command/presenter_controls"
        const val HARDWARE_VOLUME_CHANNEL = "command/hardware_volume"
        const val NOTIFICATION_MIRROR_CHANNEL = "command/notification_mirror"
        const val CALL_AUDIO_CHANNEL = "command/call_audio"
        const val CLIPBOARD_MEDIA_CHANNEL = "command/clipboard_media"
        const val REMOTE_KEYBOARD_IME_CHANNEL = "command/remote_keyboard_ime"
        const val PHONE_MEDIA_BRIDGE_CHANNEL = "command/phone_media_bridge"
    }

    private sealed class PendingShare {
        class File(val id: String) : PendingShare()
        class Text(val id: String, val text: String, val subject: String?) : PendingShare()
    }

    private val worker = Executors.newSingleThreadExecutor()
    private val sources = mutableMapOf<String, Uri>()
    // Um descritor por arquivo enviado, só tocado na thread do worker; fechado ao liberar, falhar ou sair.
    private val descriptors = mutableMapOf<String, ParcelFileDescriptor>()
    private val pending = ArrayDeque<PendingShare>()
    private var channel: MethodChannel? = null
    private var shortcutChannel: MethodChannel? = null
    private var presenterChannel: MethodChannel? = null
    private var presenterVolumeInterceptEnabled = false
    private var hardwareVolumeChannel: MethodChannel? = null
    private var audioVolumeInterceptEnabled = false
    private var phoneCompanionPlugin: PhoneCompanionPlugin? = null
    private var mediaSessionPlugin: CommandMediaSessionPlugin? = null
    private var pcAudioPlayerPlugin: PcAudioPlayerPlugin? = null
    private var pcMicUplinkPlugin: PcMicUplinkPlugin? = null
    private var smsBridgePlugin: SmsBridgePlugin? = null
    private var pcVideoPlayerPlugin: PcVideoPlayerPlugin? = null
    private var notificationMirrorChannel: MethodChannel? = null
    private var callAudioChannel: MethodChannel? = null
    private var clipboardMediaChannel: MethodChannel? = null
    private var remoteKeyboardImeChannel: MethodChannel? = null
    private var phoneMediaBridgeChannel: MethodChannel? = null
    private var phoneMediaObserver: PhoneMediaSessionObserver? = null
    private var pendingShortcutUri: String? = null
    private var picker: MethodChannel.Result? = null
    private var pendingPhoneStatePermissionResult: MethodChannel.Result? = null
    private var pendingMicPermissionCallback: ((Boolean) -> Unit)? = null
    private var pendingSmsPermissionsCallback: ((Boolean) -> Unit)? = null
    private val micPermissionLauncher =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            val cb = pendingMicPermissionCallback
            pendingMicPermissionCallback = null
            cb?.invoke(granted)
        }
    private val smsPermissionsLauncher =
        registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { results ->
            val cb = pendingSmsPermissionsCallback
            pendingSmsPermissionsCallback = null
            val granted = (results[Manifest.permission.READ_SMS] == true) &&
                (results[Manifest.permission.SEND_SMS] == true)
            cb?.invoke(granted)
        }
    private val phoneStatePermissionLauncher =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            val pendingResult = pendingPhoneStatePermissionResult
            pendingPhoneStatePermissionResult = null
            CommandCallStateMonitor.sync(this)
            pendingResult?.success(granted)
        }
    private val pickUploadLauncher =
        registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { activityResult ->
            val result = picker ?: return@registerForActivityResult
            picker = null
            val uri = activityResult.data?.data
            if (activityResult.resultCode != RESULT_OK || uri?.scheme != "content") {
                result.success(null)
                return@registerForActivityResult
            }
            val id = UUID.randomUUID().toString()
            sources[id] = uri
            describeSource(id, result)
        }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "command/share_upload")
        shortcutChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHORTCUTS_CHANNEL)
        presenterChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PRESENTER_CONTROLS_CHANNEL)
        presenterChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "setKeepScreenOn" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(null)
                }
                "setVolumeKeyIntercept" -> {
                    presenterVolumeInterceptEnabled = call.argument<Boolean>("enabled") ?: false
                    result.success(null)
                }
                "hasGyroscope" -> {
                    val sensorManager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
                    val hasGyro = sensorManager?.getDefaultSensor(Sensor.TYPE_GYROSCOPE) != null
                    result.success(hasGyro)
                }
                else -> result.notImplemented()
            }
        }
        hardwareVolumeChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            HARDWARE_VOLUME_CHANNEL,
        )
        hardwareVolumeChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "setVolumeKeyIntercept" -> {
                    audioVolumeInterceptEnabled = call.argument<Boolean>("enabled") ?: false
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        phoneCompanionPlugin?.dispose()
        phoneCompanionPlugin = PhoneCompanionPlugin(this, flutterEngine.dartExecutor.binaryMessenger)
        mediaSessionPlugin?.dispose()
        mediaSessionPlugin = CommandMediaSessionPlugin(this, flutterEngine.dartExecutor.binaryMessenger)
        pcAudioPlayerPlugin?.dispose()
        pcAudioPlayerPlugin = PcAudioPlayerPlugin(flutterEngine.dartExecutor.binaryMessenger)
        pcMicUplinkPlugin?.dispose()
        pcMicUplinkPlugin = PcMicUplinkPlugin(
            this,
            flutterEngine.dartExecutor.binaryMessenger,
        ) { callback ->
            pendingMicPermissionCallback = callback
            micPermissionLauncher.launch(Manifest.permission.RECORD_AUDIO)
        }
        smsBridgePlugin?.dispose()
        smsBridgePlugin = SmsBridgePlugin(
            this,
            flutterEngine.dartExecutor.binaryMessenger,
        ) { callback ->
            pendingSmsPermissionsCallback = callback
            smsPermissionsLauncher.launch(
                arrayOf(
                    Manifest.permission.READ_SMS,
                    Manifest.permission.SEND_SMS,
                    Manifest.permission.READ_CONTACTS,
                ),
            )
        }
        pcVideoPlayerPlugin?.dispose()
        pcVideoPlayerPlugin = PcVideoPlayerPlugin(
            flutterEngine.dartExecutor.binaryMessenger,
            flutterEngine.renderer,
        )
        notificationMirrorChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NOTIFICATION_MIRROR_CHANNEL,
        )
        callAudioChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CALL_AUDIO_CHANNEL,
        )
        clipboardMediaChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CLIPBOARD_MEDIA_CHANNEL,
        )
        remoteKeyboardImeChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            REMOTE_KEYBOARD_IME_CHANNEL,
        )
        remoteKeyboardImeChannel?.setMethodCallHandler { call, result ->
            val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            val imeComponent = ComponentName(this, CommandRemoteKeyboardService::class.java).flattenToShortString()
            when (call.method) {
                "isImeEnabled" -> {
                    val enabled = imm?.enabledInputMethodList?.any {
                        it.id == imeComponent || it.serviceName == CommandRemoteKeyboardService::class.java.name
                    } == true
                    result.success(enabled)
                }
                "isImeSelected" -> {
                    val current = Settings.Secure.getString(contentResolver, Settings.Secure.DEFAULT_INPUT_METHOD).orEmpty()
                    val selected = current == imeComponent ||
                        current.endsWith(CommandRemoteKeyboardService::class.java.simpleName)
                    result.success(selected)
                }
                "openImeSettings" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    } catch (_: Exception) {
                        // Best-effort settings launch.
                    }
                    result.success(null)
                }
                "showImePicker" -> {
                    runOnUiThread { imm?.showInputMethodPicker() }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        phoneMediaBridgeChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PHONE_MEDIA_BRIDGE_CHANNEL,
        )
        phoneMediaObserver?.stop()
        phoneMediaObserver = PhoneMediaSessionObserver(this) { snapshot ->
            runOnUiThread {
                phoneMediaBridgeChannel?.invokeMethod("onMediaStateChanged", snapshot)
            }
        }
        phoneMediaBridgeChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> result.success(phoneMediaObserver?.start() == true)
                "stop" -> {
                    phoneMediaObserver?.stop()
                    result.success(null)
                }
                "getCurrentMedia" -> result.success(phoneMediaObserver?.getCurrentSnapshot())
                "sendMediaCommand" -> {
                    val command = call.argument<String>("command").orEmpty()
                    result.success(phoneMediaObserver?.sendCommand(command) == true)
                }
                else -> result.notImplemented()
            }
        }
        clipboardMediaChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "readClipboardImage" -> {
                    worker.execute {
                        when (val read = ClipboardMediaHelper.readClipboardImage(this)) {
                            is ClipboardMediaHelper.ReadImageResult.None ->
                                runOnUiThread { result.success(null) }
                            is ClipboardMediaHelper.ReadImageResult.Success ->
                                runOnUiThread {
                                    result.success(
                                        mapOf(
                                            "bytes" to read.bytes,
                                            "mimeType" to read.mimeType,
                                        ),
                                    )
                                }
                            is ClipboardMediaHelper.ReadImageResult.Error ->
                                runOnUiThread { result.error(read.code, read.message, null) }
                        }
                    }
                }
                "writeClipboardImage" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val mimeType = call.argument<String>("mimeType") ?: "image/png"
                    if (bytes == null || bytes.isEmpty()) {
                        result.error("MISSING_IMAGE", "Image bytes must not be empty.", null)
                    } else if (bytes.size > ClipboardMediaHelper.MAX_IMAGE_BYTES) {
                        result.error(
                            ClipboardMediaHelper.ERROR_TOO_LARGE,
                            "Clipboard image exceeds 10 MiB limit.",
                            null,
                        )
                    } else if (ClipboardMediaHelper.normalizeAllowedMimeType(mimeType) == null) {
                        result.error(
                            ClipboardMediaHelper.ERROR_UNSUPPORTED_MIME,
                            "Unsupported clipboard image MIME type.",
                            null,
                        )
                    } else {
                        worker.execute {
                            try {
                                val written = ClipboardMediaHelper.writeClipboardImage(
                                    applicationContext,
                                    bytes,
                                    mimeType,
                                )
                                runOnUiThread { result.success(written) }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error(
                                        "CLIPBOARD_IMAGE_WRITE_FAILED",
                                        e.message ?: "Failed to write clipboard image.",
                                        null,
                                    )
                                }
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
        callAudioChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "isPermissionGranted" -> {
                    result.success(CallAudioConfigStore.isPermissionGranted(this))
                }
                "requestPermission" -> {
                    if (CallAudioConfigStore.isPermissionGranted(this)) {
                        CommandCallStateMonitor.sync(this)
                        result.success(true)
                    } else if (pendingPhoneStatePermissionResult != null) {
                        result.success(false)
                    } else {
                        pendingPhoneStatePermissionResult = result
                        phoneStatePermissionLauncher.launch(Manifest.permission.READ_PHONE_STATE)
                    }
                }
                "openAppSettings" -> {
                    try {
                        val intent = Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.fromParts("package", packageName, null),
                        ).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "getConfig" -> {
                    result.success(CallAudioConfigStore.getConfig(this).toMap())
                }
                "setConfig" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    val trigger = call.argument<String>("trigger")
                        ?: CallAudioConfigStore.TRIGGER_RINGING
                    val pauseMedia = call.argument<Boolean>("pauseMedia") ?: true
                    val muteSystemAudio = call.argument<Boolean>("muteSystemAudio") ?: false
                    val autoResume = call.argument<Boolean>("autoResume") ?: true
                    CallAudioConfigStore.saveConfig(
                        context = this,
                        enabled = enabled,
                        trigger = trigger,
                        pauseMedia = pauseMedia,
                        muteSystemAudio = muteSystemAudio,
                        autoResume = autoResume,
                    )
                    CommandCallStateMonitor.sync(this)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        CommandCallStateMonitor.setForegroundListener { payload ->
            callAudioChannel?.invokeMethod("onCallStateChanged", payload)
        }
        CommandCallStateMonitor.sync(this)
        notificationMirrorChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "isPermissionGranted" -> {
                    result.success(NotificationMirrorConfigStore.isPermissionGranted(this))
                }
                "openPermissionSettings" -> {
                    try {
                        val intent = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "getInstalledApps" -> {
                    worker.execute {
                        try {
                            val apps = NotificationMirrorConfigStore.getInstalledLaunchableApps(this)
                            runOnUiThread { result.success(apps) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error(
                                    "GET_INSTALLED_APPS_FAILED",
                                    e.message ?: "Failed to query installed apps",
                                    null,
                                )
                            }
                        }
                    }
                }
                "getConfig" -> {
                    result.success(
                        mapOf(
                            "enabled" to NotificationMirrorConfigStore.isEnabled(this),
                            "allowedPackages" to NotificationMirrorConfigStore.getAllowedPackages(this).toList(),
                        ),
                    )
                }
                "setConfig" -> {
                    try {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val packages = call.argument<List<*>>("allowedPackages")
                            ?.mapNotNull { it as? String }
                            ?: emptyList()
                        NotificationMirrorConfigStore.saveConfig(this, enabled, packages)
                        if (!enabled) {
                            NativeNotificationForwarder.resetConnectionAndCache()
                        }
                        result.success(null)
                    } catch (e: Exception) {
                        result.error(
                            "SET_CONFIG_FAILED",
                            e.message ?: "Failed to save notification mirror config",
                            null,
                        )
                    }
                }
                "setTarget" -> {
                    val baseUrl = call.argument<String>("baseUrl")?.trim().orEmpty()
                    val certPin = call.argument<String>("controlCertificatePin")
                    val apiKey = call.argument<String>("apiKey")
                    val acceptLanguage = call.argument<String>("acceptLanguage")?.trim().orEmpty()
                    val controlCredential = call.argument<String>("controlCredential")
                    val appContext = applicationContext
                    worker.execute {
                        if (baseUrl.isEmpty()) {
                            NativeNotificationForwarder.clearTarget(appContext)
                        } else {
                            NativeNotificationForwarder.updateTarget(
                                appContext,
                                MirrorTargetConfig(
                                    baseUrl = baseUrl,
                                    controlCertificatePin = certPin,
                                    apiKey = apiKey,
                                    acceptLanguage = acceptLanguage.ifEmpty { "pt-BR" },
                                    controlCredential = controlCredential,
                                ),
                            )
                        }
                        runOnUiThread { result.success(null) }
                    }
                }
                "clearTarget" -> {
                    val appContext = applicationContext
                    worker.execute {
                        NativeNotificationForwarder.clearTarget(appContext)
                        runOnUiThread { result.success(null) }
                    }
                }
                "dismissNotification" -> {
                    val key = call.argument<String>("notificationKey").orEmpty()
                    result.success(CommandNotificationListenerService.dismissFromPc(key))
                }
                "replyNotification" -> {
                    val key = call.argument<String>("notificationKey").orEmpty()
                    val replyText = call.argument<String>("replyText").orEmpty()
                    result.success(CommandNotificationListenerService.replyFromPc(key, replyText))
                }
                "triggerNotificationAction" -> {
                    val key = call.argument<String>("notificationKey").orEmpty()
                    val actionIndex = call.argument<Int>("actionIndex") ?: -1
                    result.success(CommandNotificationListenerService.triggerActionFromPc(key, actionIndex))
                }
                else -> result.notImplemented()
            }
        }
        shortcutChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeInitialShortcut" -> {
                    val uri = pendingShortcutUri
                    pendingShortcutUri = null
                    result.success(uri)
                }
                "updateWidgetRoutineBinding" -> {
                    val routineId = call.argument<String>("routineId")
                    val routineName = call.argument<String>("routineName")
                    val requiresConfirmation =
                        call.argument<Boolean>("requiresConfirmation") ?: true
                    val pinGuardEnabled =
                        call.argument<Boolean>("pinGuardEnabled") ?: false
                    CommandWidgetProvider.saveRoutineBinding(
                        context = this,
                        routineId = routineId,
                        routineName = routineName,
                        requiresConfirmation = requiresConfirmation,
                        pinGuardEnabled = pinGuardEnabled,
                    )
                    CommandWidgetProvider.updateWidgets(this)
                    result.success(null)
                }
                "syncDeckCatalog" -> {
                    val payload = call.arguments as? Map<*, *>
                    DeckCatalogStore.saveCatalogFromMethodCall(this, payload)
                    DeckWidgetProvider.updateAllWidgets(this)
                    TileService.requestListeningState(
                        applicationContext,
                        ComponentName(applicationContext, CommandQuickTileService::class.java),
                    )
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        receive(intent, deliverShortcutLive = false)
        channel?.setMethodCallHandler { call, result ->
            val id = call.argument<String>("id")
            when (call.method) {
                "pick" -> {
                    if (picker != null) {
                        result.error("PICKER_BUSY", null, null)
                    } else {
                        picker = result
                        pickUploadLauncher.launch(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        })
                    }
                }
                "next" -> {
                    when (val next = pending.removeFirstOrNull()) {
                        null -> result.success(null)
                        is PendingShare.File -> describeSource(next.id, result)
                        is PendingShare.Text -> result.success(
                            mapOf(
                                "type" to "text",
                                "id" to next.id,
                                "text" to next.text,
                                "subject" to next.subject
                            )
                        )
                    }
                }
                "read" -> {
                    val uri = id?.let(sources::get)
                    val size = call.argument<Number>("size")?.toLong()
                    val offset = call.argument<Number>("offset")?.toLong()
                    val length = call.argument<Int>("length")
                    if (uri == null || offset == null || offset < 0 || length == null || length !in 1..MAX_READ) {
                        result.error("UNREADABLE", null, null)
                    } else {
                        runIo(result, onError = { worker.execute { closeDescriptor(id) } }) {
                            val descriptor = openDescriptor(id, uri)
                            if (descriptor.statSize != size) throw IOException()
                            val bytes = ByteArray(length)
                            var total = 0
                            while (total < length) {
                                val read = Os.pread(descriptor.fileDescriptor, bytes, total, length - total, offset + total)
                                if (read <= 0) break
                                total += read
                            }
                            if (total == length) bytes else bytes.copyOf(total)
                        }
                    }
                }
                "release" -> {
                    if (id != null) {
                        sources.remove(id)
                        worker.execute { closeDescriptor(id) }
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun openDescriptor(id: String, uri: Uri): ParcelFileDescriptor =
        descriptors.getOrPut(id) { contentResolver.openFileDescriptor(uri, "r") ?: throw IOException() }

    private fun closeDescriptor(id: String) {
        try {
            descriptors.remove(id)?.close()
        } catch (_: IOException) {
        }
    }

    private fun describeSource(id: String, result: MethodChannel.Result) {
        val uri = sources[id]
        if (uri == null) {
            result.error("UNREADABLE", null, null)
            return
        }
        runIo(result, onError = { sources.remove(id) }) {
            val name = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { if (it.moveToFirst()) it.getString(0) else null }
                ?: throw IOException()
            val length = contentResolver.openFileDescriptor(uri, "r")?.use {
                Os.lseek(it.fileDescriptor, 0, OsConstants.SEEK_SET)
                it.statSize
            } ?: -1
            if (length < 0) throw IOException()
            mapOf("type" to "file", "id" to id, "name" to name, "length" to length)
        }
    }

    private fun runIo(result: MethodChannel.Result, onError: () -> Unit = {}, action: () -> Any) {
        worker.execute {
            try {
                val value = action()
                runOnUiThread { result.success(value) }
            } catch (_: Exception) {
                runOnUiThread {
                    onError()
                    result.error("UNREADABLE", "Escolha um arquivo local cujo provedor permita leitura por posição.", null)
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        receive(intent, deliverShortcutLive = true)
    }

    private fun receive(intent: Intent, deliverShortcutLive: Boolean) {
        if (intent.action == Intent.ACTION_VIEW) {
            val uri = intent.dataString
            if (!uri.isNullOrBlank()) {
                intent.data = null
                if (deliverShortcutLive && shortcutChannel != null) {
                    shortcutChannel?.invokeMethod("onShortcut", uri)
                } else {
                    pendingShortcutUri = uri
                }
            }
            return
        }
        val uris = when (intent.action) {
            Intent.ACTION_SEND -> listOfNotNull(
                IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)
            )
            Intent.ACTION_SEND_MULTIPLE ->
                IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)
            else -> return
        }
        val contentUris = uris.orEmpty().filter { it.scheme == "content" }
        var enqueued = false
        if (contentUris.isNotEmpty()) {
            contentUris.take((32 - sources.size).coerceAtLeast(0)).forEach {
                val id = UUID.randomUUID().toString()
                sources[id] = it
                pending.addLast(PendingShare.File(id))
                enqueued = true
            }
            intent.removeExtra(Intent.EXTRA_STREAM)
        } else if (intent.action == Intent.ACTION_SEND) {
            val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
                ?: intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
            val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT)
                ?: intent.getCharSequenceExtra(Intent.EXTRA_SUBJECT)?.toString()
            if (!sharedText.isNullOrEmpty() && pending.size < 32) {
                val id = UUID.randomUUID().toString()
                pending.addLast(PendingShare.Text(id, sharedText, subject))
                enqueued = true
            }
            intent.removeExtra(Intent.EXTRA_TEXT)
            intent.removeExtra(Intent.EXTRA_SUBJECT)
        }
        if (enqueued) {
            channel?.invokeMethod("pending", null)
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (presenterVolumeInterceptEnabled &&
            (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP || event.keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)
        ) {
            if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                val direction = if (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP) "up" else "down"
                presenterChannel?.invokeMethod("onVolumeKey", direction)
            }
            return true
        }
        if (audioVolumeInterceptEnabled &&
            (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP || event.keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)
        ) {
            if (event.action == KeyEvent.ACTION_DOWN) {
                val direction = if (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP) "up" else "down"
                hardwareVolumeChannel?.invokeMethod("onVolumeKey", direction)
            }
            if (event.action == KeyEvent.ACTION_DOWN || event.action == KeyEvent.ACTION_UP) {
                return true
            }
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onResume() {
        super.onResume()
        CommandCallStateMonitor.sync(this)
    }

    override fun onPause() {
        presenterVolumeInterceptEnabled = false
        audioVolumeInterceptEnabled = false
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        super.onPause()
    }

    override fun onDestroy() {
        presenterVolumeInterceptEnabled = false
        audioVolumeInterceptEnabled = false
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        CommandCallStateMonitor.setForegroundListener(null)
        CommandCallStateMonitor.unregister()
        phoneCompanionPlugin?.dispose()
        phoneCompanionPlugin = null
        mediaSessionPlugin?.dispose()
        mediaSessionPlugin = null
        pcAudioPlayerPlugin?.dispose()
        pcAudioPlayerPlugin = null
        pcMicUplinkPlugin?.dispose()
        pcMicUplinkPlugin = null
        smsBridgePlugin?.dispose()
        smsBridgePlugin = null
        pcVideoPlayerPlugin?.dispose()
        pcVideoPlayerPlugin = null
        channel?.setMethodCallHandler(null)
        shortcutChannel?.setMethodCallHandler(null)
        presenterChannel?.setMethodCallHandler(null)
        hardwareVolumeChannel?.setMethodCallHandler(null)
        notificationMirrorChannel?.setMethodCallHandler(null)
        callAudioChannel?.setMethodCallHandler(null)
        clipboardMediaChannel?.setMethodCallHandler(null)
        remoteKeyboardImeChannel?.setMethodCallHandler(null)
        phoneMediaBridgeChannel?.setMethodCallHandler(null)
        phoneMediaObserver?.stop()
        phoneMediaObserver = null
        worker.execute {
            descriptors.keys.toList().forEach(::closeDescriptor)
        }
        worker.shutdown()
        super.onDestroy()
    }
}
