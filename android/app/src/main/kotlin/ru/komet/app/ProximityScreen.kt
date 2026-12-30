package ru.komet.app

import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.PowerManager

object ProximityScreen {
    private const val TAG = "komet:proximity"

    private val externalOutputs = buildSet {
        add(AudioDeviceInfo.TYPE_WIRED_HEADSET)
        add(AudioDeviceInfo.TYPE_WIRED_HEADPHONES)
        add(AudioDeviceInfo.TYPE_BLUETOOTH_SCO)
        add(AudioDeviceInfo.TYPE_BLUETOOTH_A2DP)
        add(AudioDeviceInfo.TYPE_USB_HEADSET)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            add(AudioDeviceInfo.TYPE_BLE_HEADSET)
        }
    }

    private var lock: PowerManager.WakeLock? = null

    @Synchronized
    fun set(ctx: Context, wanted: Boolean) {
        if (wanted && !hasExternalOutput(ctx)) acquire(ctx) else release()
    }

    @Synchronized
    fun release() {
        val held = lock ?: return
        lock = null
        if (held.isHeld) held.release(PowerManager.RELEASE_FLAG_WAIT_FOR_NO_PROXIMITY)
    }

    private fun acquire(ctx: Context) {
        if (lock?.isHeld == true) return
        val power = ctx.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
        if (!power.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK)) return
        val fresh = power.newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, TAG)
        fresh.setReferenceCounted(false)
        fresh.acquire()
        lock = fresh
    }

    private fun hasExternalOutput(ctx: Context): Boolean {
        val audio = ctx.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return false
        return audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { it.type in externalOutputs }
    }
}
