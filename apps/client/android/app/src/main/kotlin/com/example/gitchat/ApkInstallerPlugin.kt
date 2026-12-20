package com.example.gitchat

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Safe Android PackageInstaller bridge for the in-app updater.
 *
 * Only installs a locally verified APK whose package name matches this app.
 * Uses PackageInstaller.SessionParams(MODE_FULL_INSTALL) with
 * setAppPackageName so Android shows accurate app identity and verifies the
 * package. Status callbacks are delivered via a package-scoped broadcast
 * PendingIntent with FLAG_MUTABLE (required so the system can attach the
 * confirmation intent on Android 12-16).
 */
class ApkInstallerPlugin(private val activity: FlutterActivity) {
    companion object {
        private const val CHANNEL = "gitchat/apk_installer"
        private const val ACTION_STATUS = "com.example.gitchat.APK_INSTALL_STATUS"
    }

    private var pendingResult: MethodChannel.Result? = null
    private var pendingSessionId: Int? = null
    private var receiverRegistered = false

    private val statusReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent == null) return
            val status = intent.getIntExtra(
                PackageInstaller.EXTRA_STATUS,
                PackageInstaller.STATUS_FAILURE,
            )
            val message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
            when (status) {
                PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                    @Suppress("DEPRECATION")
                    val confirm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableExtra(PackageInstaller.EXTRA_INTENT, Intent::class.java)
                    } else {
                        intent.getParcelableExtra(PackageInstaller.EXTRA_INTENT) as? Intent
                    }
                    if (confirm != null) {
                        confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        activity.startActivity(confirm)
                    } else {
                        finishError("INSTALL_CONFIRM_MISSING", "Install confirmation unavailable", status)
                    }
                }
                PackageInstaller.STATUS_SUCCESS -> {
                    pendingResult?.success("success")
                    pendingResult = null
                    abandon(cleanupOnly = true)
                }
                PackageInstaller.STATUS_FAILURE_ABORTED,
                PackageInstaller.STATUS_FAILURE_BLOCKED,
                PackageInstaller.STATUS_FAILURE_CONFLICT,
                PackageInstaller.STATUS_FAILURE_INCOMPATIBLE,
                PackageInstaller.STATUS_FAILURE_INVALID,
                PackageInstaller.STATUS_FAILURE_STORAGE -> {
                    finishError(
                        "INSTALL_FAILED",
                        message ?: "Installation failed (status $status)",
                        status,
                    )
                }
                else -> {
                    finishError("INSTALL_FAILED", message ?: "Installation failed", status)
                }
            }
        }
    }

    private fun finishError(code: String, message: String, status: Int) {
        pendingResult?.error(code, "$message [status=$status]", null)
        pendingResult = null
        abandon(cleanupOnly = true)
    }

    private fun abandon(cleanupOnly: Boolean) {
        val id = pendingSessionId
        pendingSessionId = null
        if (id != null) {
            try {
                activity.packageManager.packageInstaller.abandonSession(id)
            } catch (_: Exception) {
                // Session may already be finished/closed.
            }
        }
    }

    private fun registerReceiverOnce() {
        if (receiverRegistered) return
        val filter = IntentFilter(ACTION_STATUS)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                activity.registerReceiver(statusReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                activity.registerReceiver(statusReceiver, filter)
            }
            receiverRegistered = true
        } catch (_: Exception) {
            receiverRegistered = false
        }
    }

    private fun install(apkPath: String, expectedPackage: String?, result: MethodChannel.Result) {
        if (expectedPackage != null && expectedPackage != activity.packageName) {
            result.error("PACKAGE_MISMATCH", "APK package does not match installed app", null)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !activity.packageManager.canRequestPackageInstalls()
        ) {
            result.error(
                "INSTALL_PERMISSION_REQUIRED",
                "Allow install unknown apps for GitChat, then retry.",
                null,
            )
            return
        }
        if (pendingResult != null) {
            result.error("INSTALL_BUSY", "An installation is already in progress", null)
            return
        }
        val file = File(apkPath)
        if (!file.exists() || !file.isFile) {
            result.error("APK_NOT_FOUND", "Downloaded APK not found", null)
            return
        }
        registerReceiverOnce()
        pendingResult = result
        try {
            val installer = activity.packageManager.packageInstaller
            val params = PackageInstaller.SessionParams(
                PackageInstaller.SessionParams.MODE_FULL_INSTALL,
            )
            params.setAppPackageName(activity.packageName)
            val sessionId = installer.createSession(params)
            pendingSessionId = sessionId
            installer.openSession(sessionId).use { session ->
                file.inputStream().use { input ->
                    session.openOutputStream().use { output ->
                        input.copyTo(output)
                        output.flush()
                    }
                }
                val statusIntent = Intent(ACTION_STATUS).setPackage(activity.packageName)
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
                val pendingIntent = PendingIntent.getBroadcast(
                    activity,
                    sessionId,
                    statusIntent,
                    flags,
                )
                session.commit(pendingIntent.intentSender)
            }
        } catch (e: Exception) {
            finishError("INSTALL_FAILED", e.message ?: "Could not start installer", -1)
        }
    }

    private fun openInstallPermissionSettings() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                val intent = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${activity.packageName}"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                activity.startActivity(intent)
            } catch (_: Exception) {
                // Settings screen unavailable; caller shows guidance.
            }
        }
    }

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "canInstall" -> {
                    val allowed = Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                        activity.packageManager.canRequestPackageInstalls()
                    result.success(allowed)
                }
                "installApk" -> {
                    val path = call.argument<String>("path")
                    val packageName = call.argument<String>("packageName")
                    if (path.isNullOrEmpty()) {
                        result.error("INVALID_PATH", "Missing APK path", null)
                    } else {
                        install(path, packageName, result)
                    }
                }
                "openInstallSettings" -> {
                    openInstallPermissionSettings()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }
}
