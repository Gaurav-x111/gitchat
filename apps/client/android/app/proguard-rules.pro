# GitChat release hardening: obfuscate app classes, keep platform entry
# points that reflection/JNI/Rust FFI depend on, strip debug logging.

# Flutter engine entry points (JNI callbacks into Dart).
-keep class io.flutter.embedding.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class io.flutter.util.** { *; }
-keep class com.example.gitchat.MainActivity { *; }
-keep class androidx.work.** { *; }

# JNI / Rust FFI symbols (flutter_rust_bridge native libglue lookups).
-keepclasseswithmembernames class * {
    native <methods>;
}
-keep class com.sun.jna.** { *; }

# Plugins that use reflection / annotation-driven registration.
-keep class org.webrtc.** { *; }
-keep class com.hiennv.flutter_callkit_incoming.** { *; }
-keep class com.cloudwebrtc.webrtc.** { *; }
-keep class com.google.firebase.** { *; }
-keep class com.google.android.gms.** { *; }
-keep class io.flutter.plugins.firebase.** { *; }
-keep class com.dexterous.** { *; }
-keep class com.baseflow.permissionhandler.** { *; }
-keep class com.linusu.flutter_web_auth_2.** { *; }
-keep class xyz.luan.audioplayers.** { *; }
-keep class dev.fluttercommunity.plus.** { *; }
-keep class com.ryanheise.** { *; }

# Generated plugin registrant + platform interfaces.
-keep class io.flutter.plugins.GeneratedPluginRegistrant { *; }

# Strip verbose/debug/info Android logs in release builds.
-assumenosideeffects class android.util.Log {
    public static *** d(...);
    public static *** v(...);
    public static *** i(...);
}

# Keep symbol names out of release traces (no LineNumberTable retention).
-renamesourcefileattribute SourceFile

# Flutter deferred components (Play Core) are unused in standalone APKs
-dontwarn com.google.android.play.core.splitcompat.SplitCompatApplication
-dontwarn com.google.android.play.core.splitinstall.SplitInstallException
-dontwarn com.google.android.play.core.splitinstall.SplitInstallManager
-dontwarn com.google.android.play.core.splitinstall.SplitInstallManagerFactory
-dontwarn com.google.android.play.core.splitinstall.SplitInstallRequest$Builder
-dontwarn com.google.android.play.core.splitinstall.SplitInstallRequest
-dontwarn com.google.android.play.core.splitinstall.SplitInstallSessionState
-dontwarn com.google.android.play.core.splitinstall.SplitInstallStateUpdatedListener
-dontwarn com.google.android.play.core.tasks.OnFailureListener
-dontwarn com.google.android.play.core.tasks.OnSuccessListener
-dontwarn com.google.android.play.core.tasks.Task
