// apps/client/lib/features/settings/screens/settings_screen.dart
import 'dart:async';

import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, MethodChannel, PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/security/app_logger.dart';
import '../../../core/security/runtime_integrity_service.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/pq_fingerprint.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../../src/rust/core_service.dart';
import '../../../core/theme/smooth_mode.dart';
import '../../di/feature_providers.dart';
import '../../di/providers.dart';
import '../../di/message_providers.dart';
import '../../di/pq_providers.dart';
import '../../updates/update_screen.dart';
import 'storage_cleanup_screen.dart';
import '../../bots/bot_providers.dart';
import '../../bots/widgets/git_hub_bots_settings.dart';
import '../../profile/widgets/profile_status_sheet.dart';
import '../../../engines/backup/github_backup_provider.dart';
import '../../../engines/backup/google_drive_backup_provider.dart';
import '../../../engines/backup/local_backup_provider.dart';

Future<void> _openByDefaultSettings(BuildContext context) async {
  const channel = MethodChannel('gitchat/app_links');
  try {
    final opened =
        await channel.invokeMethod<bool>('openByDefaultSettings') ?? false;
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'On this Android version, enable GitHub links via App info → Open by default.'),
      ));
    }
  } on PlatformException {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'Could not open link settings. Use App info → Open by default → github.com.'),
      ));
    }
  } on Object catch (_) {
    // Non-Android platforms have no equivalent screen.
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Link settings are only available on Android.'),
      ));
    }
  }
}

/// Panic wipe: deletes the server account, then every local secret —
/// Keystore tokens, the Drift message DB, and cached peer keys — and
/// returns to the sign-in screen. Irreversible; caller confirms first.
Future<void> wipeAccountAndLocalData(
    BuildContext context, WidgetRef ref) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Delete account & wipe keys?'),
      content: const Text(
        'Your GitChat account, posts, messages, and uploaded media will be '
        'permanently deleted, and all keys/tokens on this device erased. '
        'This cannot be undone.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Delete everything'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  try {
    await ref.read(dioClientProvider).delete<dynamic>('/account');
  } catch (_) {
    // Offline: local wipe below still proceeds.
  }
  try {
    await ref.read(secureSessionStoreProvider).deleteAll();
  } catch (_) {}
  try {
    final db = ref.read(appDatabaseProvider);
    await db.delete(db.messages).go();
    await db.delete(db.offlineInbox).go();
  } catch (_) {}
  clearPeerCache();
  try {
    await ref.read(authNotifierProvider.notifier).signOut();
  } catch (_) {}
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Account deleted and local data wiped.')),
    );
    context.go('/auth');
  }
}

class _IntegrityTile extends StatefulWidget {
  const _IntegrityTile({required this.colors});
  final AppColors colors;
  @override
  State<_IntegrityTile> createState() => _IntegrityTileState();
}

class _IntegrityTileState extends State<_IntegrityTile> {
  late final Future<RuntimeIntegrityReport> _report =
      const RuntimeIntegrityService().checkIntegrity();

  @override
  Widget build(BuildContext context) => FutureBuilder<RuntimeIntegrityReport>(
        future: _report,
        builder: (context, snapshot) {
          final report = snapshot.data;
          final compromised = report?.isCompromised() ?? false;
          final warning = report?.hasWarning ?? false;
          return _Tile(
            icon: compromised ? Icons.warning_amber : Icons.shield_outlined,
            title: 'Device integrity',
            subtitle: compromised
                ? 'Warning: tampering detected — key export blocked'
                : warning
                    ? 'Environment warnings (emulator/root signals)'
                    : 'No tampering signals detected',
            colors: widget.colors,
            onTap: () {},
          );
        },
      );
}

String _statusSubtitle(WidgetRef ref, String username) {
  if (username.isEmpty) return 'No status set';
  final status = ref.watch(profileStatusProvider(username));
  return status.isEmpty
      ? 'No status set'
      : '${status.emoji} ${status.displayText}';
}

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsNotifierProvider);
    final auth = ref.watch(authNotifierProvider);
    final github = ref.watch(githubBackupProvider);
    final local = ref.watch(localBackupProvider);
    final drive = ref.watch(googleDriveBackupProvider);
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;

    return Scaffold(
      backgroundColor: colors.bgCanvas,
      appBar: AppBar(
        title: const Text('Settings'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/messages'),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSpacing.feedMaxWidth),
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: pagePadding(context),
              vertical: AppSpacing.xl,
            ),
            child: Column(
              children: [
                _Section(
                  title: 'ACCOUNT',
                  colors: colors,
                  children: [
                    _AccountTile(
                      username: auth.user?.username ?? 'devuser',
                      avatarUrl: auth.user?.avatarUrl ?? '',
                      colors: colors,
                    ),
                    _Tile(
                      icon: Icons.emoji_emotions_outlined,
                      title: 'Edit status',
                      subtitle: _statusSubtitle(ref, auth.user?.username ?? ''),
                      colors: colors,
                      onTap: () => showEditStatusSheet(
                        context,
                        ref,
                        auth.user?.username ?? '',
                      ),
                    ),
                    ref.watch(pqIdentityProvider).when(
                          data: (identity) => _IdentityCard(
                            identity: identity,
                            colors: colors,
                          ),
                          loading: () => const Padding(
                            padding: EdgeInsets.all(AppSpacing.md),
                            child: LinearProgressIndicator(),
                          ),
                          error: (error, _) => Padding(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            child: Text(
                              'Identity unavailable: ${userVisibleError(error)}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ),
                    _Tile(
                      icon: Icons.logout_outlined,
                      title: 'Sign out',
                      subtitle: 'Return to the sign-in screen',
                      colors: colors,
                      onTap: () async {
                        final botRepo = ref.read(botRepositoryProvider);
                        await botRepo?.revokeTokensOnSignOut();
                        await botRepo?.wipeAll();
                        await ref.read(authNotifierProvider.notifier).signOut();
                        if (context.mounted) context.go('/auth');
                      },
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xl),
                _Section(
                  title: 'P2P NETWORK',
                  colors: colors,
                  children: [
                    _Tile(
                      icon: Icons.link_outlined,
                      title: 'Node status',
                      subtitle: 'iroh endpoint is ready to connect',
                      colors: colors,
                      onTap: () {},
                    ),
                    _SwitchTile(
                      icon: Icons.bolt_outlined,
                      title: 'Auto-connect on startup',
                      subtitle: 'Join the P2P network when the app launches',
                      value: settings.autoConnectP2P,
                      colors: colors,
                      onChanged: (value) => ref
                          .read(settingsNotifierProvider.notifier)
                          .setAutoConnectP2P(value),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xl),
                _Section(
                  title: 'BACKUPS',
                  colors: colors,
                  children: [
                    _Tile(
                      icon: Icons.cloud_outlined,
                      title: 'GitHub repository',
                      subtitle: github.isConfigured
                          ? 'Token saved · ${github.statusMessage}'
                          : 'Export chat history to a private repo',
                      colors: colors,
                      badge: null,
                      onTap: () => _showGitHubDialog(context, ref, github),
                    ),
                    _SwitchTile(
                      icon: Icons.toggle_on_outlined,
                      title: 'Enable GitHub backup',
                      subtitle: 'Use GitHub as the active backup provider',
                      value: settings.backupProvider ==
                          GitHubBackupProvider.providerId,
                      colors: colors,
                      onChanged: (value) => ref
                          .read(settingsNotifierProvider.notifier)
                          .setBackupProvider(
                              value ? GitHubBackupProvider.providerId : null),
                    ),
                    _Tile(
                      icon: Icons.drive_file_move_outlined,
                      title: 'Google Drive',
                      subtitle: 'Sync an archive to drive.appdata',
                      colors: colors,
                      onTap: () => _showDriveStatus(context, drive),
                    ),
                    _SwitchTile(
                      icon: Icons.toggle_on_outlined,
                      title: 'Enable Google Drive backup',
                      subtitle:
                          'Use Google Drive as the active backup provider',
                      value: settings.backupProvider ==
                          GoogleDriveBackupProvider.providerId,
                      colors: colors,
                      onChanged: (value) => ref
                          .read(settingsNotifierProvider.notifier)
                          .setBackupProvider(value
                              ? GoogleDriveBackupProvider.providerId
                              : null),
                    ),
                    _Tile(
                      icon: Icons.folder_zip_outlined,
                      title: 'Local encrypted ZIP',
                      subtitle: local.lastResult?.success == true
                          ? local.statusMessage
                          : 'Export or restore an encrypted archive',
                      colors: colors,
                      onTap: () => _showLocalBackupDialog(context, local),
                    ),
                    _SwitchTile(
                      icon: Icons.toggle_on_outlined,
                      title: 'Enable local backup',
                      subtitle:
                          'Use the local encrypted archive as the active provider',
                      value: settings.backupProvider ==
                          LocalBackupProvider.providerId,
                      colors: colors,
                      onChanged: (value) => ref
                          .read(settingsNotifierProvider.notifier)
                          .setBackupProvider(
                              value ? LocalBackupProvider.providerId : null),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xl),
                _Section(
                  title: 'GITHUB BOTS',
                  colors: colors,
                  children: [
                    GitHubBotsSettings(colors: colors),
                  ],
                ),
                const SizedBox(height: AppSpacing.xl),
                _Section(
                  title: 'APPEARANCE',
                  colors: colors,
                  children: [
                    _SwitchTile(
                      icon: Icons.dark_mode_outlined,
                      title: 'Dark mode',
                      subtitle: 'GitHub Dark Dimmed theme',
                      value: settings.isDarkMode,
                      colors: colors,
                      onChanged: (value) => ref
                          .read(settingsNotifierProvider.notifier)
                          .setDarkMode(value),
                    ),
                    _SmoothModeTile(colors: colors),
                  ],
                ),
                const SizedBox(height: AppSpacing.xl),
                _Section(
                  title: 'PRIVACY & SECURITY',
                  colors: colors,
                  children: [
                    _SwitchTile(
                      icon: Icons.screenshot_monitor_outlined,
                      title: 'Block Screenshots & Screen Recording',
                      subtitle: 'FLAG_SECURE app-wide + recents cover',
                      value: settings.blockScreenshots,
                      colors: colors,
                      onChanged: (value) => ref
                          .read(settingsNotifierProvider.notifier)
                          .setBlockScreenshots(value),
                    ),
                    _SwitchTile(
                      icon: Icons.notifications_off_outlined,
                      title: 'Hide Message Preview on Lock Screen',
                      subtitle: 'Show "New encrypted message" instead of text',
                      value: settings.hideMessagePreview,
                      colors: colors,
                      onChanged: (value) => ref
                          .read(settingsNotifierProvider.notifier)
                          .setHideMessagePreview(value),
                    ),
                    _AppLockTile(colors: colors),
                    _IntegrityTile(colors: colors),
                    _Tile(
                      icon: Icons.delete_forever_outlined,
                      title: 'Delete Account & Wipe Keys',
                      subtitle: 'Erase server account + all local keys/data',
                      colors: colors,
                      onTap: () =>
                          unawaited(wipeAccountAndLocalData(context, ref)),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xl),
                _Section(
                  title: 'STORAGE & UPDATES',
                  colors: colors,
                  children: [
                    _Tile(
                      icon: Icons.sd_storage_outlined,
                      title: 'Storage & Cleanup',
                      subtitle: 'Review cached media and free up space',
                      colors: colors,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const StorageCleanupScreen(),
                        ),
                      ),
                    ),
                    _Tile(
                      icon: Icons.system_update_alt_outlined,
                      title: 'Check for Updates',
                      subtitle: 'Download and verify the latest APK',
                      colors: colors,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const UpdateScreen(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xl),
                _Section(
                  title: 'LINKS',
                  colors: colors,
                  children: [
                    _Tile(
                      icon: Icons.open_in_browser_outlined,
                      title: 'Open GitHub links in GitChat',
                      subtitle:
                          'Enable “Open supported links → github.com” so GitHub URLs open in-app',
                      colors: colors,
                      onTap: () => unawaited(_openByDefaultSettings(context)),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xl),
                _Section(
                  title: 'ABOUT',
                  colors: colors,
                  children: [
                    _Tile(
                      icon: Icons.info_outline,
                      title: 'Version',
                      subtitle: 'v1.0.0',
                      colors: colors,
                      onTap: () {},
                    ),
                    _Tile(
                      icon: Icons.privacy_tip_outlined,
                      title: 'Privacy',
                      subtitle:
                          'Hybrid Post-Quantum E2EE (X25519 + ML-KEM-768, AES-256-GCM) · P2P via iroh',
                      colors: colors,
                      onTap: () {},
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xl),
                // Attribution signature: cc @Gaurav-x111 -> own repo screen.
                Center(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppSpacing.sm),
                    onTap: () => context.push('/repo/Gaurav-x111/gitchat'),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                        vertical: AppSpacing.sm,
                      ),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: 'cc ',
                              style: TextStyle(
                                color: colors.textSecondary,
                                fontSize: 15,
                                fontStyle: FontStyle.italic,
                                fontFamily: 'serif',
                              ),
                            ),
                            TextSpan(
                              text: '@Gaurav-x111',
                              style: TextStyle(
                                color: colors.accentBlue,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                fontStyle: FontStyle.italic,
                                letterSpacing: 1.1,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.xl),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static void _showSnack(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  static Future<void> _showGitHubDialog(
    BuildContext context,
    WidgetRef ref,
    GitHubBackupProvider provider,
  ) async {
    final controller = TextEditingController(text: provider.token ?? '');
    String? updateMessage;
    final action = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('GitHub backup'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Paste a GitHub personal access token with public_repo scope (add repo only if you want private repos). '
              'It is stored only on this device.',
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: controller,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Personal access token',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(0),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () async {
              final result = await provider.updateHistory();
              updateMessage = result.message ??
                  (result.success ? 'History updated.' : 'Update failed.');
              if (dialogContext.mounted) Navigator.of(dialogContext).pop(2);
            },
            child: const Text('Update history'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(1),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    final token = controller.text;
    controller.dispose();
    if (action == 1) {
      final result = await provider.saveToken(token);
      ref.invalidate(githubBackupProvider);
      if (context.mounted) {
        _showSnack(context, result.message ?? 'GitHub token saved.');
      }
    } else if (action == 2) {
      ref.invalidate(githubBackupProvider);
      if (context.mounted) {
        _showSnack(context, updateMessage ?? 'History update finished.');
      }
    }
  }

  static Future<void> _showLocalBackupDialog(
    BuildContext context,
    LocalBackupProvider provider,
  ) async {
    final passphrase = TextEditingController(text: provider.passphrase);
    final path = TextEditingController(text: provider.outputFile);
    final action = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Local encrypted ZIP'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: passphrase,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Passphrase',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: path,
              decoration: const InputDecoration(
                labelText: 'Archive path (optional)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(0),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(2),
            child: const Text('Restore'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(1),
            child: const Text('Export'),
          ),
        ],
      ),
    );
    final secret = passphrase.text;
    final target = path.text.trim();
    passphrase.dispose();
    path.dispose();
    if (action == null || action == 0) return;

    final result = action == 1
        ? await provider.exportBackup(
            passphrase: secret,
            outputFile: target.isEmpty ? null : target,
          )
        : await provider.restoreBackup(
            passphrase: secret,
            backupFile: target.isEmpty ? null : target,
          );
    if (context.mounted) {
      _showSnack(context, result.message ?? 'Local backup finished.');
    }
  }

  static void _showDriveStatus(
    BuildContext context,
    GoogleDriveBackupProvider provider,
  ) {
    _showSnack(
      context,
      provider.statusMessage.isEmpty
          ? GoogleDriveBackupProvider.notConfiguredMessage
          : provider.statusMessage,
    );
  }
}

class _IdentityCard extends StatelessWidget {
  const _IdentityCard({required this.identity, required this.colors});

  final IdentityInfo identity;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    final hasIdentity = identity.nodeId.isNotEmpty;
    final pq = identity.pqEnabled && identity.mlkem768PublicKeyB64.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        children: [
          Icon(
            pq ? Icons.verified_outlined : Icons.key_outlined,
            size: 20,
            color: pq ? const Color(0xFF3FB950) : colors.textSecondary,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hasIdentity
                      ? 'Identity & encryption'
                      : 'No native PQ identity',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  hasIdentity
                      ? 'iroh ${truncateKey(identity.nodeId, head: 10, tail: 6)}'
                      : 'Web fallback · HTTP inbox only',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (pq)
                  Text(
                    'ML-KEM-768 ${pqFingerprint(identity.mlkem768PublicKeyB64)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Copy public key',
            icon: const Icon(Icons.copy_outlined, size: 18),
            onPressed: hasIdentity
                ? () async {
                    final value = pq
                        ? identity.mlkem768PublicKeyB64
                        : identity.x25519PublicKeyB64;
                    await Clipboard.setData(ClipboardData(text: value));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Public key copied')),
                      );
                    }
                  }
                : null,
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.colors,
    required this.children,
  });

  final String title;
  final AppColors colors;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(
                left: AppSpacing.md, bottom: AppSpacing.sm),
            child: Text(title, style: Theme.of(context).textTheme.labelSmall),
          ),
          Container(
            decoration: BoxDecoration(
              color: colors.bgSurface,
              borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
              border: Border.all(color: colors.borderSubtle),
            ),
            child: Column(children: children),
          ),
        ],
      );
}

class _AccountTile extends StatelessWidget {
  const _AccountTile({
    required this.username,
    required this.avatarUrl,
    required this.colors,
  });

  final String username;
  final String avatarUrl;
  final AppColors colors;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            GithubAvatar(
              username: username,
              url: avatarUrl,
              radius: 22,
              backgroundColor: colors.bgElevated,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('@$username',
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text('Signed in with GitHub',
                      style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
      );
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.colors,
    required this.onTap,
    this.badge,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final AppColors colors;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          hoverColor: colors.bgElevated,
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md, vertical: AppSpacing.md),
            child: Row(
              children: [
                Icon(icon, size: 20, color: colors.textSecondary),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium),
                      const SizedBox(height: 2),
                      Text(subtitle,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
                if (badge != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
                    decoration: BoxDecoration(
                      color: colors.bgElevated,
                      borderRadius: BorderRadius.circular(AppSpacing.sm),
                      border: Border.all(color: colors.borderSubtle),
                    ),
                    child: Text(badge!,
                        style: TextStyle(
                            fontSize: 10, color: colors.textSecondary)),
                  ),
                const SizedBox(width: AppSpacing.sm),
                Icon(Icons.chevron_right,
                    size: 18, color: colors.textSecondary),
              ],
            ),
          ),
        ),
      );
}

class _SmoothModeTile extends ConsumerWidget {
  const _SmoothModeTile({required this.colors});

  final AppColors colors;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(smoothModeProvider);
    return _Tile(
      icon: Icons.speed_outlined,
      title: 'Smooth Mode',
      subtitle: '${mode.label} · ${mode.description}',
      colors: colors,
      onTap: () => unawaited(_pick(context, ref, mode)),
    );
  }

  Future<void> _pick(
      BuildContext context, WidgetRef ref, SmoothMode current) async {
    final picked = await showModalBottomSheet<SmoothMode>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text('Smooth Mode',
                  style: Theme.of(sheetContext).textTheme.titleMedium),
            ),
            for (final mode in SmoothMode.values)
              ListTile(
                title: Text(mode.label),
                subtitle: Text(mode.description),
                trailing: mode == current ? const Icon(Icons.check) : null,
                onTap: () => Navigator.of(sheetContext).pop(mode),
              ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    ref.read(smoothModeProvider.notifier).setMode(picked);
  }
}

class _AppLockTile extends ConsumerWidget {
  const _AppLockTile({required this.colors});

  final AppColors colors;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lock = ref.watch(appLockProvider);
    return ListenableBuilder(
      listenable: lock,
      builder: (context, _) => _SwitchTile(
        icon: Icons.lock_outline,
        title: 'App Lock',
        subtitle: lock.enabled
            ? 'Require biometrics or device PIN on launch'
            : 'Off — unlock never required',
        value: lock.enabled,
        colors: colors,
        onChanged: (value) => unawaited(_setEnabled(context, ref, value)),
      ),
    );
  }

  Future<void> _setEnabled(
      BuildContext context, WidgetRef ref, bool value) async {
    final lock = ref.read(appLockProvider);
    if (value) {
      // Enabling requires proof the device can authenticate (service
      // contract); failure leaves App Lock off rather than locking the
      // user out with no way to unlock.
      final result = await lock.authenticateAction('Enable App Lock');
      if (!result.ok) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(result.message ??
                  'App Lock was not enabled: authentication unavailable.'),
            ),
          );
        }
        return;
      }
    }
    lock.setEnabled(value);
  }
}

class _SwitchTile extends StatelessWidget {
  const _SwitchTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.colors,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final AppColors colors;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        child: Row(
          children: [
            Icon(icon, size: 20, color: colors.textSecondary),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      );
}
