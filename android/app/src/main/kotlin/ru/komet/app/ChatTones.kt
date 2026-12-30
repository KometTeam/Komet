package ru.komet.app

import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.RingtoneManager
import android.media.ToneGenerator
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

object ChatTones {
    private const val FLUTTER_PREFS = "FlutterSharedPreferences"
    private const val KEY = "flutter.chat_tones"
    private const val CHANNEL_PREFIX = "komet_chat_tone_"

    private fun entry(ctx: Context, account: Long, chatId: Long): JSONObject? = try {
        val raw = ctx.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE)
            .getString(KEY, null)
        raw?.let { JSONObject(it).optJSONObject("$account/$chatId") }
    } catch (e: Exception) {
        Log.w("ChatTones", "tones unreadable: ${e.message}")
        null
    }

    private fun uriOf(entry: JSONObject?, field: String): Uri? =
        entry?.optString(field)?.takeIf { it.isNotEmpty() }?.let(Uri::parse)

    fun messageTone(ctx: Context, account: Long, chatId: Long): Uri? =
        if (account == 0L) null else uriOf(entry(ctx, account, chatId), "m")

    fun callTone(ctx: Context, account: Long, callerId: Long): Uri? =
        if (account == 0L || callerId == 0L) null
        else uriOf(entry(ctx, account, account xor callerId), "c")

    fun messageChannel(
        ctx: Context,
        parentId: String,
        account: Long,
        chatId: Long,
        title: String,
        shortcutId: String,
    ): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return parentId
        val manager = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val parent = manager.getNotificationChannel(parentId)
        val tone = messageTone(ctx, account, chatId)
            ?.takeIf { parent?.importance != NotificationManager.IMPORTANCE_NONE }
        val prefix = "$CHANNEL_PREFIX${chatId}_"
        val wanted = tone?.let { prefix + Integer.toHexString(signature(it, parent).hashCode()) }
        for (channel in manager.notificationChannels) {
            if (channel.id.startsWith(prefix) && channel.id != wanted) {
                manager.deleteNotificationChannel(channel.id)
            }
        }
        if (wanted == null) return parentId
        if (manager.getNotificationChannel(wanted) == null) {
            val importance = parent?.importance ?: NotificationManager.IMPORTANCE_HIGH
            val channel = NotificationChannel(wanted, title, importance).apply {
                setSound(
                    tone,
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_NOTIFICATION_COMMUNICATION_INSTANT)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build(),
                )
                if (parent != null) {
                    enableVibration(parent.shouldVibrate())
                    vibrationPattern = parent.vibrationPattern
                    enableLights(parent.shouldShowLights())
                    lightColor = parent.lightColor
                    lockscreenVisibility = parent.lockscreenVisibility
                    setShowBadge(parent.canShowBadge())
                    group = parent.group
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    setConversationId(parentId, shortcutId)
                }
            }
            manager.createNotificationChannel(channel)
        }
        return wanted
    }
}

private fun signature(tone: Uri, parent: NotificationChannel?): String =
    if (parent == null) tone.toString()
    else listOf(
        tone,
        parent.importance,
        parent.shouldVibrate(),
        parent.shouldShowLights(),
        parent.lockscreenVisibility,
        parent.canShowBadge(),
    ).joinToString("|")

object TonePicker {
    private const val CHANNEL = "ru.komet.app/tones"
    private const val PICK_REQUEST = 7731

    private var pending: MethodChannel.Result? = null

    fun attach(messenger: BinaryMessenger, activity: Activity) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "pick" -> pick(
                    activity,
                    call.argument<String>("kind") == "call",
                    call.argument<String>("current"),
                    call.argument<String>("title"),
                    result,
                )
                "title" -> result.success(
                    call.argument<String>("uri")?.let { titleOf(activity, Uri.parse(it)) },
                )
                else -> result.notImplemented()
            }
        }
    }

    private fun pick(
        activity: Activity,
        call: Boolean,
        current: String?,
        title: String?,
        result: MethodChannel.Result,
    ) {
        pending?.success(mapOf("status" to "cancelled"))
        val type = if (call) RingtoneManager.TYPE_RINGTONE else RingtoneManager.TYPE_NOTIFICATION
        val intent = Intent(RingtoneManager.ACTION_RINGTONE_PICKER).apply {
            putExtra(RingtoneManager.EXTRA_RINGTONE_TYPE, type)
            putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_DEFAULT, true)
            putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_SILENT, false)
            putExtra(RingtoneManager.EXTRA_RINGTONE_DEFAULT_URI, defaultUri(call))
            putExtra(
                RingtoneManager.EXTRA_RINGTONE_EXISTING_URI,
                current?.let(Uri::parse) ?: defaultUri(call),
            )
            title?.let { putExtra(RingtoneManager.EXTRA_RINGTONE_TITLE, it) }
        }
        try {
            pending = result
            activity.startActivityForResult(intent, PICK_REQUEST)
        } catch (_: ActivityNotFoundException) {
            pending = null
            result.success(mapOf("status" to "unavailable"))
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != PICK_REQUEST) return
        val result = pending ?: return
        pending = null
        if (resultCode != Activity.RESULT_OK) {
            result.success(mapOf("status" to "cancelled"))
            return
        }
        @Suppress("DEPRECATION")
        val uri = data?.getParcelableExtra<Uri>(RingtoneManager.EXTRA_RINGTONE_PICKED_URI)
        val isDefault = uri == null || RingtoneManager.isDefault(uri)
        result.success(
            if (isDefault) mapOf("status" to "default")
            else mapOf("status" to "picked", "uri" to uri.toString()),
        )
    }

    private fun defaultUri(call: Boolean): Uri =
        if (call) Settings.System.DEFAULT_RINGTONE_URI else Settings.System.DEFAULT_NOTIFICATION_URI

    private fun titleOf(ctx: Context, uri: Uri): String? = try {
        RingtoneManager.getRingtone(ctx, uri)?.getTitle(ctx)
    } catch (_: Exception) {
        null
    }
}

object Ringback {
    private var generator: ToneGenerator? = null

    @Synchronized
    fun set(on: Boolean) {
        if (on) start() else stop()
    }

    private fun start() {
        if (generator != null) return
        try {
            generator = ToneGenerator(AudioManager.STREAM_VOICE_CALL, 80).also {
                it.startTone(ToneGenerator.TONE_SUP_RINGTONE)
            }
        } catch (e: RuntimeException) {
            Log.w("Ringback", "tone generator unavailable: ${e.message}")
            generator = null
        }
    }

    private fun stop() {
        val current = generator ?: return
        generator = null
        try {
            current.stopTone()
        } finally {
            current.release()
        }
    }
}
