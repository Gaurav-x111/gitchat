// apps/client/lib/main.dart
import 'dart:async';

import 'package:material_ui/material_ui.dart' as material;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/theme/app_theme.dart';
import 'core/notifications/push_notification_service.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'features/auth/auth_service.dart';
import 'features/call/widgets/incoming_call_listener.dart';
import 'features/di/providers.dart';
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
  runApp(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: const GitchatApp(),
    ),
  );
}

// apps/client/lib/main.dart
class GitchatApp extends ConsumerWidget {
  const GitchatApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    final router = ref.watch(routerProvider);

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
      builder: (context, child) =>
          IncomingCallListener(child: child ?? const SizedBox.shrink()),
    );
  }
}
