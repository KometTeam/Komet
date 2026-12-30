package ru.komet.app

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.util.Log

internal class IncomingCallRingtone(
    private val context: Context,
    private val audio: AudioManager,
    private val tone: Uri?,
) {
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()
    private var ringtone: Ringtone? = null

    @Synchronized
    fun start() {
        if (ringtone != null || audio.ringerMode != AudioManager.RINGER_MODE_NORMAL) return
        for (uri in candidates()) {
            try {
                val sound = RingtoneManager.getRingtone(context, uri) ?: continue
                sound.audioAttributes = attributes
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) sound.isLooping = true
                sound.play()
                ringtone = sound
                return
            } catch (error: Exception) {
                Log.w("KometFcm", "ringtone $uri failed: ${error.message}")
            }
        }
    }

    @Synchronized
    fun stop() {
        val sound = ringtone
        ringtone = null
        runCatching { sound?.stop() }
    }

    private fun candidates(): List<Uri> = listOfNotNull(
        tone,
        RingtoneManager.getActualDefaultRingtoneUri(context, RingtoneManager.TYPE_RINGTONE),
        RingtoneManager.getActualDefaultRingtoneUri(context, RingtoneManager.TYPE_NOTIFICATION),
    ).distinct()
}
