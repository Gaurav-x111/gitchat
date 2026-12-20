// apps/client/lib/main.dart
import 'dart:async';

import 'package:material_ui/material_ui.dart' as material;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/theme/app_theme.dart';
import 'core/notifications/push_notification_service.dart';
import 'core/security/runtime_integrity_service.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'features/auth/auth_service.dart';
import 'features/call/widgets/incoming_call_listener.dart';
import 'features/di/providers.dart';
import 'features/security/app_lock_gate.dart';
import 'router/app_router.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Background FCM entry point (registered before runApp; the handler
  // itself initializes Firebase in its isolate and no-ops cleanly when
  // google-services.json is absent).
  try {
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  } catch (_) {
    // Firebase unavailable (no google-services.json yet): socket push
    // and CallKit untouched.
  }
  // Best-effort OAuth cleanup: don't delay the first frame on a platform
  // channel round-trip (cold-start jank on low-end devices).
  unawaited(AuthService.clearDanglingCalls());
  final prefs = await SharedPreferences.getInstance();
  // Hardware-backed session storage: load Keystore secrets and migrate
  // (then delete) any legacy plaintext tokens before first frame.
  final secureStore = SecureSessionStore();
  try {
    await secureStore.load();
    await secureStore.migrateLegacy(prefs);
  } catch (_) {
    // Secure storage unavailable (desktop/web tests): prefs fallback.
  }
  if (prefs.getBool('block_screenshots') ?? false) {
    unawaited(applySecureFlag(true));
  }
  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        secureSessionStoreProvider.overrideWithValue(secureStore),
      ],
      child: const GitchatApp(),
    ),
  );
}

// apps/client/lib/main.dart
class GitchatApp extends ConsumerStatefulWidget {
  const GitchatApp({super.key});

  @override
  ConsumerState<GitchatApp> createState() => _GitchatAppState();
}

class _GitchatAppState extends ConsumerState<GitchatApp>
    with WidgetsBindingObserver {
  bool _covered = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // App-switcher privacy cover (only when screenshot blocking is on):
    // recents snapshots never show message content.
    final enabled = ref.read(settingsNotifierProvider).blockScreenshots;
    final cover = enabled &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.inactive);
    if (cover != _covered && mounted) {
      setState(() => _covered = cover);
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);
    final router = ref.watch(routerProvider);
    final blockScreenshots =
        ref.watch(settingsNotifierProvider).blockScreenshots;

    return MaterialApp.router(
      title: 'GitChat',
      theme: lightTheme(),
      darkTheme: darkTheme(),
      themeMode: themeMode,
      debugShowCheckedModeBanner: false,
      localizationsDelegates: const [
        material.DefaultMaterialLocalizations.delegate,
        material.DefaultWidgetsLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en', 'US')],
      routerConfig: router,
      builder: (context, child) => Stack(
        children: [
          // AppLockGate is opt-in (disabled by default): a no-op until
          // the user enables App Lock in Settings. It sits INSIDE
          // IncomingCallListener so call banners stay usable while locked.
          IncomingCallListener(
            child: AppLockGate(child: child ?? const SizedBox.shrink()),
          ),
          if (blockScreenshots && _covered)
            Positioned.fill(
              child: ColoredBox(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_outline, size: 40),
                      SizedBox(height: 12),
                      Text('GitChat is locked in the background'),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
