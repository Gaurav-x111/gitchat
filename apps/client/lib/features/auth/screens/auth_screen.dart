// apps/client/lib/features/auth/screens/auth_screen.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../di/providers.dart';

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  Future<void> _signInGitHub() async {
    await ref.read(authNotifierProvider.notifier).signInWithGitHub();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authNotifierProvider);
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final loading = auth.status == AuthStatus.loading;

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg, vertical: AppSpacing.xxl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
                maxWidth: AppSpacing.authMaxWidth),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              padding: const EdgeInsets.all(AppSpacing.xxl),
              decoration: BoxDecoration(
                color: colors.bgSurface,
                borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                border: Border.all(color: colors.borderSubtle),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // GitChat logo (renders with its own gradient fills)
                  SvgPicture.asset(
                    'assets/images/gitchat-logo.svg',
                    width: 64,
                    height: 64,
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  Text(
                    'Welcome to GitChat',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'Connect with developers, share code, build together.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  if (auth.error != null) ...[
                    const SizedBox(height: AppSpacing.lg),
                    _ErrorBanner(
                      message: auth.error!,
                      colors: colors,
                      onRetry: loading ? null : _signInGitHub,
                    ),
                  ],
                  const SizedBox(height: AppSpacing.xxl),
                  SizedBox(
                    height: 48,
                    child: FilledButton.icon(
                      onPressed: loading ? null : _signInGitHub,
                      icon: loading
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.code, size: 20),
                      label: const Text('Continue with GitHub'),
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.successGreen,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                              AppSpacing.buttonRadius),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  Text(
                    'Your messages stay peer-to-peer. No paid infrastructure, ever.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({
    required this.message,
    required this.colors,
    this.onRetry,
  });
  final String message;
  final AppColors colors;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: colors.dangerRed.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
          border: Border.all(color: colors.dangerRed.withValues(alpha: 0.4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.error_outline, size: 18, color: colors.dangerRed),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    message,
                    style:
                        TextStyle(fontSize: 12, color: colors.textPrimary),
                  ),
                ),
              ],
            ),
            if (onRetry != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            ],
          ],
        ),
      );
}
