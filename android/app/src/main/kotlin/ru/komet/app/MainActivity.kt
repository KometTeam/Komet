package ru.komet.app

import android.Manifest
import android.app.KeyguardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.nfc.NfcAdapter
import android.nfc.Tag
import android.nfc.tech.IsoDep
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.ryanheise.audioservice.AudioServiceFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import android.media.MediaCodecInfo
import android.net.Uri
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.audio.ChannelMixingAudioProcessor
import androidx.media3.common.audio.ChannelMixingMatrix
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import java.io.File
import java.net.NetworkInterface
import java.util.Collections
import java.util.Random
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : AudioServiceFragmentActivity() {

    private val channelName = "ru.komet.app/vpn_bypass"
    private val iconPackage = MainActivity::class.java.name.substringBeforeLast('.')
    private val iconComponents = mapOf(
        "MainActivity" to "$iconPackage.MainActivity",
        "MinimalIcon" to "$iconPackage.MinimalIcon",
    )

    private var nfcAdapter: NfcAdapter? = null
    private var nfcEvents: EventChannel.EventSink? = null
    private val nfcHandler = Handler(Looper.getMainLooper())
    private val nfcJitter = Random()
    private val seenPeers = HashSet<Long>()
    @Volatile private var nfcCycling = false
    private val nfcReaderCallback = NfcAdapter.ReaderCallback { tag -> onNfcTagDiscovered(tag) }

    private var noteRecorder: VideoNoteRecorder? = null
    private var screenShareDecoders: ScreenShareDecoders? = null
    private var ble: BleContactExchange? = null
    private var pendingSelfId = 0L
    private var pendingSelfPhone = 0L
    private var pendingSession = ""
    private var pendingPeer: NfcExchange.Peer? = null
    @Volatile private var exchangingEmitted = false

    private var pendingCall: Map<String, Any?>? = null
    private var pendingChat: Long = 0L
    private var pendingShare: Map<String, Any?>? = null
    private var pendingShareTask: java.util.concurrent.Future<Map<String, Any?>?>? = null
    private val shareExecutor = java.util.concurrent.Executors.newSingleThreadExecutor()
    private val shareHandler = Handler(Looper.getMainLooper())

    private companion object {
        @Volatile
        var keepAwake = false

        const val LOG_TAG = "VpnBypass"
        const val SHARE_TAG = "ShareIntake"
        const val NFC_TAG = "NfcExchange"
        const val NFC_PHASE_MIN_MS = 350L
        const val NFC_PHASE_JITTER_MS = 400
        const val BLE_PERMS_REQUEST = 7711
        const val NOTE_PERMS_REQUEST = 7712
        val NFC_READER_FLAGS = NfcAdapter.FLAG_READER_NFC_A or
            NfcAdapter.FLAG_READER_NFC_B or
            NfcAdapter.FLAG_READER_SKIP_NDEF_CHECK
    }

    private fun applyIcon(name: String) {
        val pm = packageManager
        for ((alias, className) in iconComponents) {
            val component = ComponentName(packageName, className)
            val state = if (alias == name) {
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            } else {
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            }
            pm.setComponentEnabledSetting(
                component,
                state,
                PackageManager.DONT_KILL_APP,
            )
        }
        iconComponents[name]?.let { LauncherBadge.reapply(this, it) }
        Handler(Looper.getMainLooper()).postDelayed({
            finishAndRemoveTask()
        }, 250L)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        LabeledProcessTextPlugin.install(flutterEngine)
        FileOpener.attach(flutterEngine.dartExecutor.binaryMessenger, this)
        TonePicker.attach(flutterEngine.dartExecutor.binaryMessenger, this)

        nfcAdapter = NfcAdapter.getDefaultAdapter(this)

        val decoders = ScreenShareDecoders(flutterEngine.renderer)
        screenShareDecoders = decoders
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ru.komet.app/screen_decoder",
        ).setMethodCallHandler(decoders)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ru.komet.app/nfc",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(nfcStatus())
                "start" -> {
                    val selfId = longArg(call.argument<Any>("selfId"))
                    val selfPhone = longArg(call.argument<Any>("selfPhone"))
                    if (selfId <= 0L) {
                        result.error("INVALID_ID", "selfId must be positive", null)
                    } else {
                        startNfcExchange(selfId, selfPhone)
                        result.success(null)
                    }
                }
                "stop" -> {
                    stopNfcExchange()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ru.komet.app/nfc_events",
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                nfcEvents = events
            }

            override fun onCancel(arguments: Any?) {
                nfcEvents = null
            }
        })

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "detectInterfaces" -> result.success(detectInterfaces())
                "bindToNonVpnNetwork" -> bindToNonVpnNetwork(result)
                "unbindNetwork" -> result.success(unbindNetwork())
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ru.komet.app/app_icon",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setAppIcon" -> {
                    val name = call.argument<String>("name")
                    if (name == null || !iconComponents.containsKey(name)) {
                        result.error("INVALID_ICON", "Unknown icon: $name", null)
                        return@setMethodCallHandler
                    }
                    try {
                        applyIcon(name)
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("APPLY_FAILED", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ru.komet.app/upload_service",
        ).setMethodCallHandler { call, result ->
            val ctx = this
            fun uploadIntent(call: MethodCall, action: String) =
                Intent(ctx, UploadForegroundService::class.java).apply {
                    this.action = action
                    putExtra(UploadForegroundService.EXTRA_TITLE, call.argument<String>("title"))
                    putExtra(UploadForegroundService.EXTRA_BODY, call.argument<String>("body") ?: "")
                    putExtra(UploadForegroundService.EXTRA_PROGRESS, call.argument<Int>("progress") ?: 0)
                    putExtra(
                        UploadForegroundService.EXTRA_INDETERMINATE,
                        call.argument<Boolean>("indeterminate") ?: true,
                    )
                }

            fun launch(intent: Intent, asForeground: Boolean) {
                try {
                    if (asForeground && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(intent)
                    } else {
                        startService(intent)
                    }
                } catch (e: Exception) {
                    Log.w("UploadService", "${intent.action} failed: ${e.message}")
                }
            }

            when (call.method) {
                "start" -> {
                    launch(uploadIntent(call, UploadForegroundService.ACTION_START), true)
                    result.success(null)
                }
                "update" -> {
                    launch(uploadIntent(call, UploadForegroundService.ACTION_UPDATE), false)
                    result.success(null)
                }
                "stop" -> {
                    launch(
                        Intent(ctx, UploadForegroundService::class.java).apply {
                            action = UploadForegroundService.ACTION_STOP
                        },
                        false,
                    )
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ru.komet.app/video_note",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "permission" -> requestNotePermissions(result)
                "init" -> {
                    val front = call.argument<Boolean>("front") ?: true
                    val cameraId = call.argument<String>("cameraId")
                    val size = call.argument<Int>("size") ?: 480
                    val fps = call.argument<Int>("fps") ?: 30
                    val rec = VideoNoteRecorder(
                        applicationContext,
                        flutterEngine.renderer,
                        size,
                        fps,
                    )
                    noteRecorder?.dispose()
                    noteRecorder = rec
                    rec.init(front, cameraId, result)
                }
                "start" -> noteRecorder?.start(result)
                    ?: result.error("NOT_READY", "recorder not initialized", null)
                "switch" -> noteRecorder?.switchCamera(result)
                    ?: result.error("NOT_READY", "recorder not initialized", null)
                "torch" -> noteRecorder?.setTorch(
                    call.argument<Boolean>("on") ?: false,
                    result,
                )
                    ?: result.error("NOT_READY", "recorder not initialized", null)
                "stop" -> noteRecorder?.stop(result)
                    ?: result.error("NOT_READY", "recorder not initialized", null)
                "amplitude" -> result.success(noteRecorder?.amplitude() ?: 0)
                "merge" -> {
                    val inputs = call.argument<List<String>>("inputs").orEmpty()
                    val output = call.argument<String>("output")
                    if (inputs.isEmpty() || output == null) {
                        result.error("BAD_ARGS", "inputs and output required", null)
                    } else {
                        val main = Handler(Looper.getMainLooper())
                        Thread {
                            try {
                                Mp4Concat.concat(inputs, output)
                                main.post { result.success(output) }
                            } catch (e: Exception) {
                                main.post { result.error("MERGE_FAILED", e.message, null) }
                            }
                        }.start()
                    }
                }
                "dispose" -> {
                    noteRecorder?.dispose()
                    noteRecorder = null
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ru.komet.app/video",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "cropSquare" -> {
                    val input = call.argument<String>("input")
                    val output = call.argument<String>("output")
                    val size = call.argument<Int>("size") ?: 480
                    if (input == null || output == null) {
                        result.error("BAD_ARGS", "input/output required", null)
                    } else {
                        cropSquare(input, output, size, result)
                    }
                }
                "probe" -> {
                    val input = call.argument<String>("input")
                    if (input == null) {
                        result.error("BAD_ARGS", "input required", null)
                    } else {
                        probeVideo(input, result)
                    }
                }
                "frames" -> {
                    val input = call.argument<String>("input")
                    val times = call.argument<List<Int>>("times")
                    if (input == null || times == null) {
                        result.error("BAD_ARGS", "input/times required", null)
                    } else {
                        videoFrames(
                            input,
                            times,
                            call.argument<Int>("size") ?: 256,
                            call.argument<Boolean>("precise") == true,
                            result,
                        )
                    }
                }
                "edit" -> editVideo(call, result)
                "editProgress" -> editVideoProgress(result)
                "editCancel" -> editVideoCancel(result)
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ru.komet.app/calls",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeInitialCall" -> {
                    val p = pendingCall
                    pendingCall = null
                    result.success(p)
                }
                "notifyAccepted" -> {
                    CallRinger.stop(call.argument<String>("conversationId"))
                    NotificationManagerCompat.from(this).cancel(CallConst.NOTIF_ID)
                    CallForegroundService.start(applicationContext, call.argument<String>("caller"))
                    result.success(null)
                }
                "ensureOngoing" -> {
                    CallForegroundService.start(applicationContext, call.argument<String>("caller"))
                    result.success(null)
                }
                "setScreenShare" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    result.success(
                        CallForegroundService.setScreenShare(
                            applicationContext,
                            enabled,
                            call.argument<String>("caller"),
                        ),
                    )
                }
                "ringIncoming" -> {
                    CallRinger.start(
                        applicationContext,
                        call.argument<String>("conversationId") ?: "",
                        call.argument<String>("tone")?.let(Uri::parse),
                    )
                    result.success(null)
                }
                "setRingback" -> {
                    Ringback.set(call.argument<Boolean>("on") ?: false)
                    result.success(null)
                }
                "setProximity" -> {
                    ProximityScreen.set(applicationContext, call.argument<Boolean>("enabled") ?: false)
                    result.success(null)
                }
                "dropOngoing" -> {
                    CallForegroundService.stop(applicationContext)
                    result.success(null)
                }
                "notifyEnded" -> {
                    CallRinger.stop(call.argument<String>("conversationId"))
                    Ringback.set(false)
                    NotificationManagerCompat.from(this).cancel(CallConst.NOTIF_ID)
                    CallForegroundService.stop(applicationContext)
                    clearCallWindowFlags()
                    result.success(null)
                }
                "cancelIncoming" -> {
                    CallRinger.stop(call.argument<String>("conversationId"))
                    NotificationManagerCompat.from(this).cancel(CallConst.NOTIF_ID)
                    result.success(null)
                }
                "canUseFullScreenIntent" -> {
                    result.success(
                        NotificationManagerCompat.from(this).canUseFullScreenIntent(),
                    )
                }
                "openFullScreenIntentSettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                        try {
                            startActivity(
                                Intent(
                                    Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT,
                                    Uri.parse("package:$packageName"),
                                ),
                            )
                        } catch (e: Exception) {
                            Log.w("KometFcm", "open FSI settings failed: ${e.message}")
                        }
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ru.komet.app/screen",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setKeepAwake" -> {
                    setKeepAwake(call.argument<Boolean>("enabled") == true)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ru.komet.app/calls_events",
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                CallEvents.sink = events
            }

            override fun onCancel(arguments: Any?) {
                CallEvents.sink = null
            }
        })

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ru.komet.app/notifications",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeInitialChat" -> {
                    stashChatOpen(intent, emit = false)
                    val chatId = pendingChat
                    pendingChat = 0L
                    result.success(if (chatId != 0L) chatId else null)
                }
                "setActiveChat" -> {
                    ChatNotifications.activeChatId = longArg(call.argument<Any>("chatId"))
                    result.success(null)
                }
                "clearActiveChat" -> {
                    ChatNotifications.activeChatId = 0L
                    result.success(null)
                }
                "cancelChat" -> {
                    KometNotifier(applicationContext).cancelChat(
                        longArg(call.argument<Any>("chatId")),
                    )
                    result.success(null)
                }
                "notifiedChats" -> {
                    result.success(KometNotifier(applicationContext).notifiedChats())
                }
                "openSystemSettings" -> {
                    openNotificationSettings()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ru.komet.app/notification_events",
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                ChatNotifications.sink = events
            }

            override fun onCancel(arguments: Any?) {
                ChatNotifications.sink = null
            }
        })

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ru.komet.app/share",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeInitialShare" -> {
                    stashShare(intent, emit = false)
                    val ready = pendingShare
                    val task = pendingShareTask
                    if (ready != null) {
                        pendingShare = null
                        result.success(ready)
                    } else if (task != null) {
                        pendingShareTask = null
                        shareExecutor.execute {
                            val payload = try {
                                task.get()
                            } catch (e: Exception) {
                                Log.w(SHARE_TAG, "materialize failed: $e")
                                null
                            }
                            shareHandler.post { result.success(payload) }
                        }
                    } else {
                        result.success(null)
                    }
                }
                "clearCache" -> {
                    ShareIntake.clearCache(applicationContext)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ru.komet.app/share_events",
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                ShareIntake.sink = events
            }

            override fun onCancel(arguments: Any?) {
                ShareIntake.sink = null
            }
        })

        ClipboardMedia.attach(flutterEngine, this)

        MediaExport.attach(flutterEngine, this)
        KeyboardCover.attach(flutterEngine, this)

        FkmChannel.attach(flutterEngine, this)
        LauncherBadge.attach(flutterEngine, this)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        MediaExport.onActivityResult(this, requestCode, resultCode, data)
        TonePicker.onActivityResult(requestCode, resultCode, data)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        if (intent?.hasExtra(CallConst.EXTRA_CALL) == true) applyCallWindowFlags()
        super.onCreate(savedInstanceState)
        FlutterHostFrame.install(this)
        applyKeepAwake()
        requestHighRefreshRate()
        intent?.let { if (it.hasExtra(CallConst.EXTRA_CALL)) stashCall(it, emit = false) }
        stashChatOpen(intent, emit = false)
        stashShare(intent, emit = false)
        Thread({ LauncherShortcuts.publish(applicationContext) }, "LauncherShortcuts").start()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.hasExtra(CallConst.EXTRA_CALL)) {
            applyCallWindowFlags()
            stashCall(intent, emit = true)
        }
        stashChatOpen(intent, emit = true)
        stashShare(intent, emit = true)
    }

    private fun stashChatOpen(source: Intent?, emit: Boolean) {
        val chatId = ChatNotifications.chatIdFrom(source)
        if (chatId == 0L) return
        source?.removeExtra(ChatNotifications.EXTRA_CHAT)
        val fromRecents =
            (source?.flags ?: 0) and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (fromRecents) return
        val sink = ChatNotifications.sink
        if (emit && sink != null) {
            sink.success(chatId)
        } else {
            pendingChat = chatId
        }
    }

    private fun openNotificationSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
        } else {
            Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", packageName, null),
            )
        }
        try {
            startActivity(intent)
        } catch (e: Exception) {
            Log.w("Notifications", "system settings failed: ${e.message}")
        }
    }

    private fun stashShare(source: Intent?, emit: Boolean) {
        if (!ShareIntake.isShare(source)) return
        val intent = source ?: return
        val snapshot = ShareIntake.snapshot(intent) ?: return
        intent.action = Intent.ACTION_MAIN
        intent.removeExtra(Intent.EXTRA_STREAM)
        intent.removeExtra(Intent.EXTRA_TEXT)
        val task = shareExecutor.submit<Map<String, Any?>?> {
            ShareIntake.materialize(applicationContext, snapshot)
        }
        if (!emit) {
            pendingShareTask = task
            return
        }
        shareExecutor.execute {
            val payload = try {
                task.get()
            } catch (e: Exception) {
                Log.w(SHARE_TAG, "materialize failed: $e")
                null
            } ?: return@execute
            shareHandler.post {
                val sink = ShareIntake.sink
                if (sink != null) sink.success(payload) else pendingShare = payload
            }
        }
    }

    private fun stashCall(intent: Intent, emit: Boolean) {
        val json = intent.getStringExtra(CallConst.EXTRA_CALL) ?: return
        val action = intent.getStringExtra(CallConst.EXTRA_ACTION) ?: CallConst.ACTION_RING
        intent.removeExtra(CallConst.EXTRA_CALL)
        intent.removeExtra(CallConst.EXTRA_ACTION)
        intent.removeExtra(CallConst.EXTRA_CALLER)
        if (action == CallConst.ACTION_ANSWER) CallRinger.stop()
        val map = mapOf<String, Any?>("data" to json, "action" to action)
        val sink = CallEvents.sink
        if (emit && sink != null) {
            sink.success(map)
        } else {
            pendingCall = map
        }
    }

    private fun applyCallWindowFlags() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON,
            )
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val km = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
            km?.requestDismissKeyguard(this, null)
        }
    }

    private fun clearCallWindowFlags() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(false)
            setTurnScreenOn(false)
        } else {
            @Suppress("DEPRECATION")
            window.clearFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON,
            )
        }
    }

    private fun setKeepAwake(enabled: Boolean) {
        keepAwake = enabled
        runOnUiThread { applyKeepAwake() }
    }

    private fun applyKeepAwake() {
        if (keepAwake) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    private fun requestHighRefreshRate() {
        val screen = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display
        } else {
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay
        } ?: return
        val current = screen.mode
        val fastest = screen.supportedModes
            .filter {
                it.physicalWidth == current.physicalWidth &&
                    it.physicalHeight == current.physicalHeight
            }
            .maxByOrNull { it.refreshRate } ?: return
        window.attributes = window.attributes.apply {
            preferredDisplayModeId = fastest.modeId
        }
    }

    // Центр-кроп видео в квадрат size×size (без искажений) через media3
    // Transformer: LAYOUT_SCALE_TO_FIT_WITH_CROP заполняет квадрат и обрезает
    // лишнее по бокам.
    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    private fun cropSquare(
        input: String,
        output: String,
        size: Int,
        result: MethodChannel.Result,
    ) {
        try {
            // Параметры энкодера как у официального клиента: H.264 ~1 Мбит/с CBR.
            val videoSettings = VideoEncoderSettings.Builder()
                .setBitrate(1_024_000)
                .setBitrateMode(MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_CBR)
                .build()
            val encoderFactory = DefaultEncoderFactory.Builder(this)
                .setRequestedVideoEncoderSettings(videoSettings)
                .build()
            val transformer = Transformer.Builder(this)
                .setEncoderFactory(encoderFactory)
                .addListener(object : Transformer.Listener {
                    override fun onCompleted(
                        composition: Composition,
                        exportResult: ExportResult,
                    ) {
                        result.success(output)
                    }

                    override fun onError(
                        composition: Composition,
                        exportResult: ExportResult,
                        exportException: ExportException,
                    ) {
                        result.error(
                            "TRANSCODE_FAILED",
                            exportException.message,
                            null,
                        )
                    }
                })
                .build()
            // Аудио в моно (как у клиента).
            val mono = ChannelMixingAudioProcessor()
            mono.putChannelMixingMatrix(ChannelMixingMatrix.create(1, 1))
            mono.putChannelMixingMatrix(ChannelMixingMatrix.create(2, 1))
            val effects = Effects(
                listOf(mono),
                listOf<Effect>(
                    Presentation.createForWidthAndHeight(
                        size,
                        size,
                        Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP,
                    ),
                ),
            )
            val edited = EditedMediaItem.Builder(
                MediaItem.fromUri(Uri.fromFile(File(input))),
            ).setEffects(effects).build()
            transformer.start(edited, output)
        } catch (e: Exception) {
            result.error("TRANSCODE_FAILED", e.message, null)
        }
    }

    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    private fun probeVideo(input: String, result: MethodChannel.Result) =
        VideoEditor.probe(input, result)

    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    private fun videoFrames(
        input: String,
        times: List<Int>,
        size: Int,
        precise: Boolean,
        result: MethodChannel.Result,
    ) = VideoEditor.frames(input, times, size, precise, result)

    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    private fun editVideo(call: MethodCall, result: MethodChannel.Result) =
        VideoEditor.edit(this, call, result)

    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    private fun editVideoProgress(result: MethodChannel.Result) =
        VideoEditor.progress(result)

    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    private fun editVideoCancel(result: MethodChannel.Result) =
        VideoEditor.cancel(result)

    private fun nfcStatus(): Map<String, Any> {
        val adapter = nfcAdapter
        return mapOf(
            "supported" to (adapter != null),
            "enabled" to (adapter?.isEnabled == true),
        )
    }

    private fun startNfcExchange(selfId: Long, selfPhone: Long) {
        val session = "%08x".format(nfcJitter.nextInt())
        NfcExchange.selfId = selfId
        NfcExchange.selfSession = session
        NfcExchange.selfPhone = selfPhone
        NfcExchange.active = true
        NfcExchange.onServed = { onNfcServed() }
        seenPeers.clear()
        exchangingEmitted = false
        pendingPeer = null
        pendingSelfId = selfId
        pendingSelfPhone = selfPhone
        pendingSession = session
        nfcCycling = true
        nfcHandler.removeCallbacksAndMessages(null)
        nfcReaderOn()
        ensureBleStarted()
    }

    private fun stopNfcExchange() {
        nfcCycling = false
        NfcExchange.active = false
        NfcExchange.selfId = 0L
        NfcExchange.selfSession = ""
        NfcExchange.selfPhone = 0L
        NfcExchange.onServed = null
        pendingPeer = null
        nfcHandler.removeCallbacksAndMessages(null)
        nfcReaderDisable()
        ble?.stop()
    }

    private fun blePermissions(): Array<String> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            arrayOf(
                Manifest.permission.BLUETOOTH_ADVERTISE,
                Manifest.permission.BLUETOOTH_SCAN,
                Manifest.permission.BLUETOOTH_CONNECT,
            )
        } else {
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
        }

    private fun hasBlePermissions(): Boolean = blePermissions().all {
        ContextCompat.checkSelfPermission(this, it) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun ensureBleStarted() {
        if (hasBlePermissions()) {
            startBle()
        } else {
            ActivityCompat.requestPermissions(this, blePermissions(), BLE_PERMS_REQUEST)
        }
    }

    private fun startBle() {
        val exchange = ble ?: BleContactExchange(applicationContext).also {
            it.onReceived = { id, phone -> revealPeer(id, phone) }
            it.onSent = { _ -> pendingPeer?.let { p -> revealPeer(p.id, p.phone) } }
            it.onError = { reason -> onBleError(reason) }
            ble = it
        }
        exchange.start(pendingSelfId, pendingSession, pendingSelfPhone)
    }

    private fun emitExchanging() {
        if (exchangingEmitted) return
        exchangingEmitted = true
        nfcEvents?.success(mapOf("event" to "exchanging"))
    }

    private fun revealPeer(id: Long, phone: Long) {
        if (id == NfcExchange.selfId || !seenPeers.add(id)) return
        nfcEvents?.success(mapOf("event" to "received", "id" to id, "phone" to phone))
    }

    private fun longArg(value: Any?): Long = when (value) {
        is Int -> value.toLong()
        is Long -> value
        else -> 0L
    }

    private fun onBleError(reason: String) {
        nfcEvents?.success(mapOf("event" to "error", "reason" to reason))
    }

    private fun onNfcServed() {
        nfcHandler.post {
            if (!NfcExchange.active) return@post
            nfcCycling = false
            nfcReaderDisable()
            emitExchanging()
        }
    }

    private var notePermResult: MethodChannel.Result? = null

    private fun isGranted(permission: String): Boolean =
        ContextCompat.checkSelfPermission(this, permission) ==
            PackageManager.PERMISSION_GRANTED

    private fun notePermissionState(): Map<String, Boolean> = mapOf(
        "camera" to isGranted(Manifest.permission.CAMERA),
        "microphone" to isGranted(Manifest.permission.RECORD_AUDIO),
    )

    private fun requestNotePermissions(result: MethodChannel.Result) {
        val state = notePermissionState()
        if (state.values.all { it } || notePermResult != null) {
            result.success(state); return
        }
        notePermResult = result
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO),
            NOTE_PERMS_REQUEST,
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == FkmChannel.NOTIF_PERMS_REQUEST) {
            FkmChannel.onPermissionResult(grantResults)
            return
        }
        if (requestCode == NOTE_PERMS_REQUEST) {
            val pending = notePermResult
            notePermResult = null
            pending?.success(notePermissionState())
            return
        }
        if (requestCode != BLE_PERMS_REQUEST) return
        if (!NfcExchange.active) return
        val granted = grantResults.isNotEmpty() &&
            grantResults.all { it == PackageManager.PERMISSION_GRANTED }
        if (granted) {
            startBle()
        } else {
            onBleError("permission")
        }
    }

    private fun nfcReaderOn() {
        if (!nfcCycling) return
        nfcReaderEnable()
        nfcHandler.postDelayed({ nfcReaderOff() }, nfcPhaseDuration())
    }

    private fun nfcReaderOff() {
        if (!nfcCycling) return
        nfcReaderDisable()
        nfcHandler.postDelayed({ nfcReaderOn() }, nfcPhaseDuration())
    }

    private fun nfcPhaseDuration(): Long =
        NFC_PHASE_MIN_MS + nfcJitter.nextInt(NFC_PHASE_JITTER_MS)

    private fun nfcReaderEnable() {
        val adapter = nfcAdapter ?: return
        try {
            adapter.enableReaderMode(this, nfcReaderCallback, NFC_READER_FLAGS, null)
        } catch (e: Exception) {
            Log.w(NFC_TAG, "enableReaderMode failed: ${e.message}")
        }
    }

    private fun nfcReaderDisable() {
        try {
            nfcAdapter?.disableReaderMode(this)
        } catch (e: Exception) {
            Log.w(NFC_TAG, "disableReaderMode failed: ${e.message}")
        }
    }

    private fun onNfcTagDiscovered(tag: Tag) {
        val isoDep = IsoDep.get(tag) ?: return
        val peer = try {
            isoDep.connect()
            NfcExchange.parsePeer(isoDep.transceive(NfcExchange.buildSelectCommand()))
        } catch (e: Exception) {
            Log.w(NFC_TAG, "transceive failed: ${e.message}")
            null
        } finally {
            try {
                isoDep.close()
            } catch (_: Exception) {
            }
        }
        if (peer == null || peer.id <= 0L) return
        nfcHandler.post {
            if (peer.id == NfcExchange.selfId) return@post
            nfcCycling = false
            nfcReaderDisable()
            emitExchanging()
            pendingPeer = peer
            ble?.connectTo(peer.session, peer.id)
            nfcHandler.postDelayed({ revealPeer(peer.id, peer.phone) }, 3000L)
        }
    }

    // Движок переживает смерть активити, пока идёт звонок или включён FKM:
    // в обоих случаях в фоне должно жить то же соединение, что и в UI.
    private fun keepEngineAlive(): Boolean = CallState.inCall || FkmState.enabled

    // Движок общий с audio_service (AudioServiceFragmentActivity.getCachedEngineId), и
    // уничтожает его AudioServicePlugin.disposeFlutterEngine, когда останавливается
    // медиа-сервис. Активити не должна рвать его из-под сервиса.
    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        screenShareDecoders?.releaseAll()
        screenShareDecoders = null
        if (!keepEngineAlive()) {
            FkmChannel.detach()
            LauncherBadge.detach()
            ChatNotifications.activeChatId = 0L
        }
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        shareExecutor.shutdown()
        KeyboardCover.detach(this)
        super.onDestroy()
    }

    override fun onResume() {
        super.onResume()
        AppState.resumed = true
        CallForegroundService.refreshTypes()
        stashChatOpen(intent, emit = true)
    }

    override fun onPause() {
        KeyboardCover.forceRelease()
        super.onPause()
        AppState.resumed = false
        if (NfcExchange.active) {
            stopNfcExchange()
            nfcEvents?.success(mapOf("event" to "cancelled"))
        }
    }

    private fun connectivityManager(): ConnectivityManager =
        getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager

    // Перечисляет активные интерфейсы: есть ли tun-туннель и какие прямые.
    private fun detectInterfaces(): Map<String, Any> {
        val tunNames = ArrayList<String>()
        val directNames = ArrayList<String>()
        val interfaces = try {
            Collections.list(NetworkInterface.getNetworkInterfaces())
        } catch (_: Exception) {
            emptyList<NetworkInterface>()
        }
        for (nif in interfaces) {
            val name = nif.name ?: continue
            val up = try {
                nif.isUp && !nif.isLoopback
            } catch (_: Exception) {
                false
            }
            if (!up) continue
            when {
                name.startsWith("tun") || name.startsWith("ppp") ||
                    name.startsWith("ipsec") || name.startsWith("wg") ->
                    tunNames.add(name)
                name.startsWith("wlan") || name.startsWith("rmnet") ||
                    name.startsWith("eth") ->
                    directNames.add(name)
            }
        }
        return mapOf(
            "hasTun" to tunNames.isNotEmpty(),
            "hasVpn" to hasVpnTransport(),
            "tunNames" to tunNames,
            "directInterfaces" to directNames,
        )
    }

    // VPN активен, даже если tun-интерфейс не виден приложению (Android 10+).
    private fun hasVpnTransport(): Boolean {
        val cm = connectivityManager()
        for (network in cm.allNetworks) {
            val caps = cm.getNetworkCapabilities(network) ?: continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) return true
            if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)) {
                return true
            }
        }
        return false
    }

    private data class Candidate(
        val network: Network,
        val iface: String?,
        val transport: String,
        val score: Int,
    )

    // Привязка к не-VPN сети. Надёжный путь — попросить систему выдать
    // подходящую сеть через NetworkCallback (валидный, привязываемый
    // Network), и лишь при тайм-ауте — перебор getAllNetworks().
    private fun bindToNonVpnNetwork(result: MethodChannel.Result) {
        val cm = connectivityManager()
        val main = Handler(Looper.getMainLooper())
        val done = AtomicBoolean(false)
        var callback: ConnectivityManager.NetworkCallback? = null

        fun finish(map: Map<String, Any?>) {
            if (!done.compareAndSet(false, true)) return
            callback?.let {
                try {
                    cm.unregisterNetworkCallback(it)
                } catch (_: Exception) {
                }
            }
            main.post { result.success(map) }
        }

        val request = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .addTransportType(NetworkCapabilities.TRANSPORT_CELLULAR)
            .addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
            .build()

        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                val caps = cm.getNetworkCapabilities(network)
                val iface = cm.getLinkProperties(network)?.interfaceName
                val transport = when {
                    caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
                        == true -> "wifi"
                    caps?.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
                        == true -> "ethernet"
                    else -> "cellular"
                }
                val ok = cm.bindProcessToNetwork(network)
                Log.i(LOG_TAG, "onAvailable iface=$iface t=$transport bound=$ok")
                finish(
                    mapOf(
                        "bound" to ok,
                        "interface" to iface,
                        "transport" to transport,
                        "reason" to if (ok) {
                            null
                        } else {
                            "bind_rejected_maybe_lockdown"
                        },
                    ),
                )
            }
        }

        callback = cb
        try {
            cm.registerNetworkCallback(request, cb)
        } catch (e: Exception) {
            Log.w(LOG_TAG, "registerNetworkCallback failed: ${e.message}")
            finish(bindByEnumeration())
            return
        }

        main.postDelayed({
            if (done.get()) return@postDelayed
            Log.w(LOG_TAG, "callback timeout — fallback to enumeration")
            finish(bindByEnumeration())
        }, 4000L)
    }

    // Запасной путь: перебор getAllNetworks(). Жёсткий фильтр — только
    // исключение VPN-транспорта; INTERNET/NOT_VPN/VALIDATED лишь повышают
    // приоритет (физическая сеть под VPN часто теряет эти capability).
    private fun bindByEnumeration(): Map<String, Any?> {
        val cm = connectivityManager()
        val networks = cm.allNetworks
        val candidates = ArrayList<Candidate>()

        for (network in networks) {
            val caps = cm.getNetworkCapabilities(network)
            val iface = cm.getLinkProperties(network)?.interfaceName
            Log.i(LOG_TAG, "net=$network iface=$iface caps=$caps")
            if (caps == null) continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) continue

            val baseScore = when {
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> 3
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> 2
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> 1
                else -> continue
            }
            val transport = when (baseScore) {
                3 -> "wifi"
                2 -> "ethernet"
                else -> "cellular"
            }
            val internet =
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            val notVpn =
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            val validated =
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
            val score = baseScore * 8 +
                (if (internet) 4 else 0) +
                (if (notVpn) 2 else 0) +
                (if (validated) 1 else 0)
            candidates.add(Candidate(network, iface, transport, score))
        }

        candidates.sortByDescending { it.score }
        Log.i(LOG_TAG, "candidates=${candidates.map { "${it.iface}:${it.score}" }}")

        if (candidates.isEmpty()) {
            return mapOf(
                "bound" to false,
                "reason" to "no_non_vpn_network(scanned=${networks.size})",
            )
        }

        for (c in candidates) {
            if (cm.bindProcessToNetwork(c.network)) {
                Log.i(LOG_TAG, "bound to ${c.iface} (${c.transport})")
                return mapOf(
                    "bound" to true,
                    "interface" to c.iface,
                    "transport" to c.transport,
                    "reason" to null,
                )
            }
            Log.w(LOG_TAG, "bindProcessToNetwork failed for ${c.iface}")
        }
        return mapOf("bound" to false, "reason" to "bind_blocked_maybe_lockdown")
    }

    private fun unbindNetwork(): Map<String, Any?> {
        connectivityManager().bindProcessToNetwork(null)
        return mapOf("bound" to false, "reason" to "unbound")
    }
}
