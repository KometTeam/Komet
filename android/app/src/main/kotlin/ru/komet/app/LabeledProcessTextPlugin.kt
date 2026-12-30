package ru.komet.app

import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.os.Build
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.systemchannels.ProcessTextChannel
import io.flutter.plugin.text.ProcessTextPlugin

class LabeledProcessTextPlugin(channel: ProcessTextChannel) : ProcessTextPlugin(channel) {
    private val packageManager: PackageManager = channel.packageManager

    override fun queryTextActions(): Map<String, String> {
        val engineLabels = super.queryTextActions()
        val infos = queryActivities().associateBy { it.activityInfo.name }
        val labels = HashMap<String, String>(engineLabels.size)
        for ((id, engineLabel) in engineLabels) {
            val info = infos[id]
            val label = when {
                info == null -> engineLabel.takeUnless { it.isBlank() || it == id }
                else -> readableLabel(info, engineLabel)
            }
            if (label != null) {
                labels[id] = label
            } else {
                Log.w(TAG, "no readable label for $id, hiding it")
            }
        }
        return labels
    }

    private fun readableLabel(info: ResolveInfo, engineLabel: String): String? {
        val activity = info.activityInfo
        val placeholders = setOf(activity.name, activity.packageName)
        fun String?.usable() = this?.trim()?.takeUnless { it.isEmpty() || it in placeholders }

        engineLabel.usable()?.let { return it }
        runCatching { activity.loadLabel(packageManager).toString() }.getOrNull().usable()
            ?.let { return it }
        return runCatching {
            packageManager.getApplicationLabel(applicationInfo(activity.packageName)).toString()
        }.getOrNull().usable()
    }

    private fun applicationInfo(packageName: String) =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getApplicationInfo(
                packageName,
                PackageManager.ApplicationInfoFlags.of(0),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getApplicationInfo(packageName, 0)
        }

    private fun queryActivities(): List<ResolveInfo> {
        val intent = Intent(Intent.ACTION_PROCESS_TEXT).setType("text/plain")
        return runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                packageManager.queryIntentActivities(intent, 0)
            }
        }.getOrElse { emptyList() }
    }

    companion object {
        private const val TAG = "LabeledProcessText"

        fun install(engine: FlutterEngine) {
            if (engine.plugins.has(LabeledProcessTextPlugin::class.java)) return
            engine.plugins.add(LabeledProcessTextPlugin(engine.processTextChannel))
        }
    }
}
