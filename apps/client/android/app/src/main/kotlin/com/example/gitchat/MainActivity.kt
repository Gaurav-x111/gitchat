package com.example.gitchat

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.content.Context
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.os.Debug
import android.provider.Settings
import android.view.WindowManager
import java.io.File
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var eventSink: EventChannel.EventSink? = null
    private var initialLink: String? = null

    private external fun nativeInitAndroidContext(context: Context)

    private fun initRustAndroidContext() {
        try {
            System.loadLibrary("gitchat_rust_core")
            nativeInitAndroidContext(applicationContext)
        } catch (e: UnsatisfiedLinkError) {
            Log.w("GitChat", "gitchat_rust_core unavailable for Android context init", e)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        initRustAndroidContext()
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ApkInstallerPlugin(this).register(flutterEngine.dartExecutor.binaryMessenger)
        initialLink = intent?.data?.toString()

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "gitchat/deeplinks")
            .setMethodCallHandler { call, result ->
                if (call.method == "getInitialLink") {
                    result.success(initialLink)
                } else {
                    result.notImplemented()
                }
            }

        // Settings -> "Open GitHub links in GitChat": jump straight to the
        // Android 12+ "Open by default" screen for this app so the user can
        // enable "Open supported links -> github.com" in one tap.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "gitchat/app_links")
            .setMethodCallHandler { call, result ->
                if (call.method == "openByDefaultSettings") {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            val intent = Intent(
                                Settings.ACTION_APP_OPEN_BY_DEFAULT_SETTINGS,
                                Uri.parse("package:$packageName"),
                            )
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    } catch (e: Exception) {
                        result.error("OPEN_BY_DEFAULT_FAILED", e.message, null)
                    }
                } else if (call.method == "setSecureFlag") {
                    // FLAG_SECURE: block screenshots/screen recording and
                    // hide content in the recents/app-switcher snapshot.
                    try {
                        val enable = call.argument<Boolean>("enabled") ?: false
                        if (enable) {
                            window.setFlags(
                                WindowManager.LayoutParams.FLAG_SECURE,
                                WindowManager.LayoutParams.FLAG_SECURE,
                            )
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SECURE_FLAG_FAILED", e.message, null)
                    }
                } else {
                    result.notImplemented()
                }
            }

        // Runtime integrity: native tamper signals for the Dart guard.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "gitchat/security")
            .setMethodCallHandler { call, result ->
                if (call.method == "checkIntegrity") {
                    result.success(integrityReport())
                } else {
                    result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "gitchat/deeplinks/events")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    initialLink?.let { events?.success(it) }
                    initialLink = null
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val link = intent.data?.toString() ?: return
        eventSink?.success(link)
    }

    private fun integrityReport(): Map<String, Boolean> {
        val debuggable = (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        val fingerprint = Build.FINGERPRINT.lowercase()
        val model = Build.MODEL.lowercase()
        val manufacturer = Build.MANUFACTURER.lowercase()
        val tags = Build.TAGS.lowercase()
        val emulator = fingerprint.contains("emulator") ||
            fingerprint.contains("sdk_gphone") ||
            model.contains("emulator") ||
            model.contains("android sdk") ||
            manufacturer.contains("genymotion") ||
            tags.contains("test-keys") && fingerprint.contains("generic")
        val rootPaths = listOf(
            "/system/app/Superuser.apk", "/system/xbin/su", "/system/bin/su",
            "/sbin/su", "/data/local/xbin/su", "/data/local/bin/su",
            "/system/sd/xbin/su", "/system/bin/failsafe/su", "/data/local/su",
            "/su/bin/su", "/apex/com.android.runtime/bin/su",
        )
        val rooted = tags.contains("test-keys") || rootPaths.any { File(it).exists() }
        var hooking = false
        try {
            val maps = File("/proc/self/maps").readLines()
            hooking = maps.any {
                val l = it.lowercase()
                l.contains("frida") || l.contains("xposed") || l.contains("substrate")
            }
        } catch (_: Exception) {
            // /proc unreadable: no hooking signal.
        }
        return mapOf(
            "debuggerAttached" to (Debug.isDebuggerConnected() || Debug.waitingForDebugger()),
            "debuggable" to debuggable,
            "emulatorSuspected" to emulator,
            "rootSuspected" to rooted,
            "hookingSuspected" to hooking,
        )
    }
}
