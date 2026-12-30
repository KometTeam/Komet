package ru.komet.app

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

object FkmChannel {
    private const val NAME = "ru.komet.app/fkm"
    const val NOTIF_PERMS_REQUEST = 7713

    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()

    private var channel: MethodChannel? = null
    private var permResult: MethodChannel.Result? = null

    fun attach(engine: FlutterEngine, activity: Activity) {
        val ctx = activity.applicationContext
        FkmState.restore(ctx)
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, NAME)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "isEnabled" -> result.success(FkmState.enabled)

                "wasEverEnabled" -> result.success(FkmState.wasEverEnabled(ctx))

                "isDismissed" -> result.success(FkmState.enabled && FkmState.dismissed)

                "restoreNotification" -> {
                    FkmState.applyDismissed(ctx, false)
                    if (FkmState.enabled) FkmService.start(ctx)
                    result.success(null)
                }

                "setEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    FkmState.applyEnabled(ctx, enabled)
                    if (enabled) FkmService.start(ctx) else FkmService.stop(ctx)
                    result.success(null)
                }

                "setConnected" -> {
                    FkmState.connected = call.argument<Boolean>("connected") ?: false
                    FkmService.refresh(ctx)
                    result.success(null)
                }

                "setUnread" -> {
                    val count = call.argument<Int>("count") ?: 0
                    if (FkmState.applyUnread(ctx, count)) FkmService.refresh(ctx)
                    result.success(null)
                }

                "showMessage" -> result.success(
                    render(ctx, call, "showMessage") { notifier, data ->
                        notifier.handle(data)
                    },
                )

                "showCall" -> result.success(
                    render(ctx, call, "showCall") { notifier, data ->
                        notifier.handle(data)
                    },
                )

                "editMessage" -> result.success(
                    render(ctx, call, "editMessage") { notifier, data ->
                        notifier.editMessage(data)
                    },
                )

                "removeMessage" -> result.success(
                    render(ctx, call, "removeMessage") { notifier, data ->
                        notifier.removeMessage(data)
                    },
                )

                "hasNotificationPermission" ->
                    result.success(NotificationManagerCompat.from(ctx).areNotificationsEnabled())

                "requestNotificationPermission" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
                        NotificationManagerCompat.from(ctx).areNotificationsEnabled()
                    ) {
                        result.success(
                            NotificationManagerCompat.from(ctx).areNotificationsEnabled(),
                        )
                    } else {
                        permResult?.success(false)
                        permResult = result
                        ActivityCompat.requestPermissions(
                            activity,
                            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                            NOTIF_PERMS_REQUEST,
                        )
                    }
                }

                "isIgnoringBatteryOptimizations" -> {
                    val power = ctx.getSystemService(Context.POWER_SERVICE) as PowerManager
                    result.success(power.isIgnoringBatteryOptimizations(ctx.packageName))
                }

                "requestIgnoreBatteryOptimizations" -> {
                    try {
                        activity.startActivity(
                            Intent(
                                Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                Uri.parse("package:${ctx.packageName}"),
                            ),
                        )
                    } catch (e: Exception) {
                        Log.w("Fkm", "battery settings failed: ${e.message}")
                    }
                    result.success(null)
                }

                "openBatteryOptimizationSettings" -> {
                    try {
                        activity.startActivity(
                            Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
                        )
                    } catch (e: Exception) {
                        Log.w("Fkm", "battery list failed: ${e.message}")
                    }
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }
    }

    // Отрисовка тянет аватарку по сети — только не на главном потоке.
    private fun render(
        ctx: Context,
        call: MethodCall,
        tag: String,
        action: (KometNotifier, Map<String, String>) -> Unit,
    ): Boolean {
        val data = call.argument<Map<String, String>>("data") ?: return false
        worker.execute {
            try {
                action(KometNotifier(ctx), data)
            } catch (e: Exception) {
                Log.w("Fkm", "$tag failed: ${e.message}")
            }
        }
        return true
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        permResult?.success(false)
        permResult = null
    }

    fun onPermissionResult(grantResults: IntArray) {
        val pending = permResult ?: return
        permResult = null
        pending.success(
            grantResults.isNotEmpty() &&
                grantResults.all { it == PackageManager.PERMISSION_GRANTED },
        )
    }

    fun notifyDisabled() = notifyDart("disabled")

    fun notifyDismissed() = notifyDart("dismissed")

    private fun notifyDart(method: String) {
        main.post {
            try {
                channel?.invokeMethod(method, null)
            } catch (e: Exception) {
                Log.w("Fkm", "notify $method failed: ${e.message}")
            }
        }
    }
}
