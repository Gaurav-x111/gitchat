// apps/client/lib/features/updates/update_screen.dart
import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/network/rate_limit_breaker.dart';
import 'update_service.dart';

class UpdateScreen extends ConsumerStatefulWidget {
  const UpdateScreen({
    super.key,
    this.service,
    this.installer,
    this.destinationDirProvider,
    this.currentVersion = kCurrentAppVersion,
  });

  final UpdateService? service;
  final ApkInstaller? installer;
  final Future<String> Function()? destinationDirProvider;
  final String currentVersion;

  @override
  ConsumerState<UpdateScreen> createState() => _UpdateScreenState();
}

class _UpdateScreenState extends ConsumerState<UpdateScreen> {
  late final UpdateService _service = widget.service ??
      UpdateService(breaker: sharedRateLimitBreaker);
  late final ApkInstaller _installer = widget.installer ?? ApkInstaller();

  bool _checking = false;
  bool _downloading = false;
  String? _error;
  UpdateCheckResult? _result;
  DownloadedUpdate? _downloaded;
  double? _progress;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _error = null;
      _downloaded = null;
    });
    try {
      final result = await _service.checkForUpdate(
        currentVersion: widget.currentVersion,
      );
      if (!mounted) return;
      setState(() {
        _result = result;
        _checking = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is UpdateException ? e.message : 'Could not check for updates.';
        _checking = false;
      });
    }
  }

  Future<void> _downloadAndInstall() async {
    final latest = _result?.latest;
    if (latest == null || _downloading) return;
    setState(() {
      _downloading = true;
      _error = null;
      _progress = null;
    });
    try {
      final dir = widget.destinationDirProvider != null
          ? await widget.destinationDirProvider!()
          : (await getTemporaryDirectory()).path;
      final downloaded = await _service.downloadAndVerify(
        latest,
        destinationDir: dir,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _progress = total != null && total > 0 ? received / total : null;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _downloaded = downloaded;
        _downloading = false;
      });
      final canInstall = await _installer.canInstall();
      if (!canInstall) {
        await _installer.openInstallSettings();
        if (mounted) {
          setState(() {
            _error =
                'Allow "Install unknown apps" for GitChat, then tap Install again.';
          });
        }
        return;
      }
      await _installer.installApk(
        path: downloaded.file.path,
        packageName: 'com.example.gitchat',
      );
    } on Object catch (e) {
      try {
        if (_downloaded == null) {
          // Ensure partially written APKs never linger after failures.
          final dir = widget.destinationDirProvider != null
              ? await widget.destinationDirProvider!()
              : (await getTemporaryDirectory()).path;
          final candidate = File('$dir/${latest.apkName}');
          if (await candidate.exists()) await candidate.delete();
        }
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _error = e is UpdateException
            ? e.message
            : 'Update failed — nothing was installed.';
        _downloading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final latest = result?.latest;
    final hasUpdate = result?.updateAvailable ?? false;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Check for updates'),
        actions: [
          IconButton(
            tooltip: 'Check again',
            onPressed: _checking ? null : _check,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_checking)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator(),
              ),
            ),
          if (_error != null)
            Container(
              key: const Key('update-error'),
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0x33F85149),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFF85149)),
              ),
              child: Text(_error!),
            ),
          if (result != null && latest != null) ...[
            Text(
              hasUpdate
                  ? 'Update available: v${result.currentVersion} → v${latest.version}'
                  : 'You are up to date (v${result.currentVersion})',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              'Release ${latest.tagName}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (latest.notes.trim().isNotEmpty)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .surfaceContainerHighest
                      .withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(latest.notes),
              ),
            const SizedBox(height: 12),
            const Text(
              'Verification: the APK is downloaded only if its SHA-256 matches '
              'SHA256SUMS.txt from the same GitHub Release. A missing, '
              'malformed, or mismatched checksum aborts installation.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFD29922)),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded,
                      color: Color(0xFFD29922), size: 20),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Play Protect may warn about an app installed outside '
                      'Google Play. $kPlayProtectGuidance',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (hasUpdate)
              FilledButton.icon(
                key: const Key('download-and-verify-update'),
                onPressed: _downloading ? null : _downloadAndInstall,
                icon: const Icon(Icons.system_update_alt),
                label: Text(
                  _downloading
                      ? 'Downloading & verifying…'
                      : (_downloaded == null ? 'Download & verify' : 'Install verified update'),
                ),
              ),
            if (_downloading && _progress != null) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: _progress),
            ],
          ],
        ],
      ),
    );
  }
}
