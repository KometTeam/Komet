package ru.komet.app

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

object FileOpener {
    private const val CHANNEL = "ru.komet.app/file_opener"
    private const val APK = "application/vnd.android.package-archive"

    fun attach(messenger: BinaryMessenger, activity: Activity) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrEmpty()) {
                        result.success("error")
                    } else {
                        result.success(open(activity, File(path), call.argument("type")))
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun open(activity: Activity, file: File, type: String?): String {
        if (!file.isFile) return "fileNotFound"
        val mime = type ?: mimeOf(file)
        if (mime == APK && !canInstall(activity)) {
            requestInstallPermission(activity)
            return "permissionDenied"
        }
        val intent = Intent(Intent.ACTION_VIEW)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
            intent.setDataAndType(Uri.fromFile(file), mime)
        } else {
            val uri = try {
                FileProvider.getUriForFile(activity, "${activity.packageName}.komet.files", file)
            } catch (e: IllegalArgumentException) {
                return "error"
            }
            intent.setDataAndType(uri, mime).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        return try {
            activity.startActivity(intent)
            "done"
        } catch (e: ActivityNotFoundException) {
            "noAppToOpen"
        } catch (e: SecurityException) {
            "error"
        }
    }

    private fun mimeOf(file: File): String {
        val extension = file.extension.lowercase()
        if (extension == "apk") return APK
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension) ?: "*/*"
    }

    private fun canInstall(activity: Activity): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            activity.packageManager.canRequestPackageInstalls()

    private fun requestInstallPermission(activity: Activity) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val intent = Intent(
            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            Uri.parse("package:${activity.packageName}"),
        )
        runCatching { activity.startActivity(intent) }
    }
}
