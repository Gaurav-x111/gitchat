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

  Future<void> _showServerUrlDialog() async {
    final notifier = ref.read(authNotifierProvider.notifier);
    await showDialog<void>(
      context: context,
      builder: (_) => _ServerUrlDialog(
        initialUrl: notifier.effectiveServerUrl,
        onSave: notifier.setServerUrlOverride,
        onTest: notifier.testServerUrl,
      ),
    );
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
                  Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onLongPress: _showServerUrlDialog,
                          child: Text(
                            'Welcome to GitChat',
                            style:
                                Theme.of(context).textTheme.headlineSmall,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Server URL',
                        icon: const Icon(Icons.settings, size: 20),
                        onPressed: loading ? null : _showServerUrlDialog,
                      ),
                    ],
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
                      onServerUrl: _showServerUrlDialog,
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
    this.onServerUrl,
  });
  final String message;
  final AppColors colors;
  final VoidCallback? onRetry;
  final VoidCallback? onServerUrl;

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
            if (onRetry != null || onServerUrl != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (onServerUrl != null)
                    TextButton(
                      onPressed: onServerUrl,
                      child: const Text('Server URL'),
                    ),
                  if (onRetry != null)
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

/// Tester dialog for the API base URL: edit, probe `/health`, save
/// (persisted + applied to the shared DioClient), or reset to default.
class _ServerUrlDialog extends StatefulWidget {
  const _ServerUrlDialog({
    required this.initialUrl,
    required this.onSave,
    required this.onTest,
  });

  final String initialUrl;
  final Future<void> Function(String?) onSave;
  final Future<String> Function(String) onTest;

  @override
  State<_ServerUrlDialog> createState() => _ServerUrlDialogState();
}

class _ServerUrlDialogState extends State<_ServerUrlDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialUrl);
  bool _testing = false;
  String? _result;
  bool _resultIsError = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _showResult(String text, {required bool isError}) {
    if (!mounted) return;
    setState(() {
      _result = text;
      _resultIsError = isError;
      _testing = false;
    });
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _result = null;
    });
    try {
      final text = await widget.onTest(_controller.text);
      _showResult(text, isError: false);
    } on FormatException catch (e) {
      _showResult(e.message, isError: true);
    } on Object catch (e) {
      _showResult(e.toString(), isError: true);
    }
  }

  Future<void> _save([String? url]) async {
    try {
      await widget.onSave(url ?? _controller.text);
      if (mounted) Navigator.of(context).pop();
    } on FormatException catch (e) {
      _showResult(e.message, isError: true);
    } on Object catch (e) {
      _showResult(e.toString(), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Server URL'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'API base URL. Test connectivity (/health) or point to a '
              'custom domain if your network blocks the default host.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Server URL',
                hintText: 'https://gitchat-server.080bei018.workers.dev',
              ),
            ),
            if (_result != null) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                _result!,
                style: TextStyle(
                  fontSize: 12,
                  color: _resultIsError ? Colors.red : Colors.green,
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _testing ? null : () => _save(null),
            child: const Text('Reset to default'),
          ),
          TextButton(
            onPressed: _testing ? null : _test,
            child: _testing
                ? const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Test connection'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _testing ? null : () => _save(),
            child: const Text('Save'),
          ),
        ],
      );
}
