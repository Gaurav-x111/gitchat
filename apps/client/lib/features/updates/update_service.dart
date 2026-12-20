// apps/client/lib/features/updates/update_service.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/network/rate_limit_breaker.dart';

/// Confirmed from `git remote get-url origin`.
const String kUpdateRepoOwner = 'Gaurav-x111';
const String kUpdateRepoName = 'gitchat';
const String kCurrentAppVersion = '1.0.0';
const String kPlayProtectGuidance =
    'Tap More details → Install anyway only after verification passes';
const String kUpdatePassivePrefsKey = 'last_update_check_ms_v1';
const Duration kUpdatePassiveInterval = Duration(hours: 24);

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Strict semver comparison. Accepts optional leading `v` and pre-release
/// suffixes; build metadata (`+...`) is ignored. Returns -1, 0 or 1.
int compareSemver(String a, String b) {
  List<Object> parse(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    s = s.split('+').first;
    final dash = s.indexOf('-');
    final pre = dash >= 0 ? s.substring(dash + 1) : null;
    final core = dash >= 0 ? s.substring(0, dash) : s;
    final parts = core.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    while (parts.length < 3) {
      parts.add(0);
    }
    return [parts[0], parts[1], parts[2], pre ?? ''];
  }

  final pa = parse(a);
  final pb = parse(b);
  for (var i = 0; i < 3; i++) {
    final c = (pa[i] as int).compareTo(pb[i] as int);
    if (c != 0) return c < 0 ? -1 : 1;
  }
  final preA = pa[3] as String;
  final preB = pb[3] as String;
  if (preA == preB) return 0;
  // A release without pre-release tag sorts after a pre-release.
  if (preA.isEmpty) return 1;
  if (preB.isEmpty) return -1;
  final idsA = preA.split('.');
  final idsB = preB.split('.');
  final len = idsA.length < idsB.length ? idsA.length : idsB.length;
  for (var i = 0; i < len; i++) {
    final an = int.tryParse(idsA[i]);
    final bn = int.tryParse(idsB[i]);
    int cmp;
    if (an != null && bn != null) {
      cmp = an.compareTo(bn);
    } else if (an != null) {
      cmp = -1;
    } else if (bn != null) {
      cmp = 1;
    } else {
      cmp = idsA[i].compareTo(idsB[i]);
    }
    if (cmp != 0) return cmp < 0 ? -1 : 1;
  }
  return idsA.length.compareTo(idsB.length).sign;
}

class UpdateRelease {
  const UpdateRelease({
    required this.version,
    required this.tagName,
    required this.notes,
    required this.htmlUrl,
    required this.apkUrl,
    required this.apkName,
    required this.checksumUrl,
  });

  final String version;
  final String tagName;
  final String notes;
  final String htmlUrl;
  final String apkUrl;
  final String apkName;
  final String checksumUrl;
}

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.currentVersion,
    required this.latest,
    required this.updateAvailable,
  });

  final String currentVersion;
  final UpdateRelease latest;
  final bool updateAvailable;
}

/// Parses `SHA256SUMS.txt` (sha256sum format) for [fileName]. Returns null
/// when missing, malformed, or ambiguous — callers MUST fail closed.
String? parseChecksumForFile(String checksums, String fileName) {
  final target = fileName.split('/').last;
  final lines = const LineSplitter().convert(checksums);
  String? found;
  final pattern = RegExp(r'^([0-9a-fA-F]{64})[ \t]+\*?(.+)$');
  for (final rawLine in lines) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final match = pattern.firstMatch(line);
    final listedName = match?.group(2)?.trim().split(RegExp(r'[\\/]')).last;
    if (match == null) {
      if (line.contains(target)) return null;
      continue;
    }
    if (listedName == target) {
      if (found != null && found != match.group(1)!.toLowerCase()) return null;
      found = match.group(1)!.toLowerCase();
    }
  }
  if (found == null || found.length != 64) return null;
  return found;
}

/// Constant-time-ish digest compare (lengths equal; compare all chars).
bool constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

class _DigestCollector implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}

class DownloadedUpdate {
  const DownloadedUpdate({
    required this.file,
    required this.sha256Hex,
  });

  final File file;
  final String sha256Hex;
}

/// GitHub Releases updater. Never uploads telemetry; respects the global
/// [RateLimitBreaker]. Installation is fail-closed on checksum problems.
class UpdateService {
  UpdateService({
    Dio? dio,
    this.owner = kUpdateRepoOwner,
    this.repo = kUpdateRepoName,
    RateLimitBreaker? breaker,
  })  : _dio = dio ?? Dio(),
        breaker = breaker ?? sharedRateLimitBreaker;

  final Dio _dio;
  final String owner;
  final String repo;
  final RateLimitBreaker breaker;

  /// Optional injectable downloader used by tests to avoid real HTTP.
  Future<Stream<List<int>>> Function(String url)? streamOpener;
  Future<String> Function(String url)? textFetcher;

  Future<Map<String, dynamic>> _fetchJson(String url) async {
    final response = await _dio.get<dynamic>(
      url,
      options: Options(headers: {'Accept': 'application/vnd.github+json'}),
    );
    final data = response.data;
    if (data is Map) return Map<String, dynamic>.from(data);
    if (data is String) {
      final decoded = jsonDecode(data);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    }
    throw const UpdateException('Unexpected release metadata format.');
  }

  Future<UpdateCheckResult> checkForUpdate({
    String currentVersion = kCurrentAppVersion,
  }) async {
    if (breaker.isOpen) {
      throw const UpdateException('Rate-limited — try again later.');
    }
    final data = await _fetchJson(
      'https://api.github.com/repos/$owner/$repo/releases/latest',
    );
    final tag = '${data['tag_name'] ?? ''}';
    final version = tag.startsWith('v') ? tag.substring(1) : tag;
    if (version.isEmpty) {
      throw const UpdateException('Latest release has no version tag.');
    }
    final notes = '${data['body'] ?? ''}';
    final htmlUrl = '${data['html_url'] ?? ''}';
    final assets = (data['assets'] is List)
        ? (data['assets'] as List).whereType<Map>()
        : const Iterable<Map>.empty();
    Map? apk;
    Map? checksum;
    for (final asset in assets) {
      final name = '${asset['name'] ?? ''}';
      if (name.toLowerCase().endsWith('.apk') && apk == null) apk = asset;
      if (name == 'SHA256SUMS.txt') checksum = asset;
    }
    final apkUrl = apk?['browser_download_url']?.toString() ?? '';
    final apkName = apk?['name']?.toString() ?? '';
    final checksumUrl = checksum?['browser_download_url']?.toString() ?? '';
    if (apkUrl.isEmpty || checksumUrl.isEmpty) {
      throw const UpdateException(
        'Release is missing an APK or SHA256SUMS.txt asset.',
      );
    }
    final latest = UpdateRelease(
      version: version,
      tagName: tag,
      notes: notes,
      htmlUrl: htmlUrl,
      apkUrl: apkUrl,
      apkName: apkName,
      checksumUrl: checksumUrl,
    );
    return UpdateCheckResult(
      currentVersion: currentVersion,
      latest: latest,
      updateAvailable: compareSemver(version, currentVersion) > 0,
    );
  }

  Future<String> _fetchText(String url) async {
    final custom = textFetcher;
    if (custom != null) return custom(url);
    final response = await _dio.get<dynamic>(
      url,
      options: Options(responseType: ResponseType.plain),
    );
    return '${response.data ?? ''}';
  }

  Future<Stream<List<int>>> _openStream(String url) async {
    final custom = streamOpener;
    if (custom != null) return custom(url);
    final response = await _dio.get<ResponseBody>(
      url,
      options: Options(
        responseType: ResponseType.stream,
        headers: {'Accept': 'application/octet-stream'},
      ),
    );
    final body = response.data;
    if (body == null) {
      throw const UpdateException('Empty download response.');
    }
    return body.stream.map((chunk) => List<int>.from(chunk));
  }

  /// Downloads the checksum list first, then streams the APK while hashing
  /// to [destinationDir]/[release.apkName]. Deletes the file and throws on
  /// mismatch, missing checksum, or malformed checksum (fail closed).
  Future<DownloadedUpdate> downloadAndVerify(
    UpdateRelease release, {
    required String destinationDir,
    void Function(int receivedBytes, int? totalBytes)? onProgress,
  }) async {
    final checksums = await _fetchText(release.checksumUrl);
    final expected = parseChecksumForFile(checksums, release.apkName);
    if (expected == null) {
      throw const UpdateException(
        'SHA256SUMS.txt is missing or malformed for this APK — refusing to install.',
      );
    }
    await Directory(destinationDir).create(recursive: true);
    final file = File('$destinationDir/${release.apkName}');
    if (await file.exists()) {
      await file.delete();
    }
    final collector = _DigestCollector();
    final hashSink = sha256.startChunkedConversion(collector);
    final sink = file.openWrite();
    var received = 0;
    try {
      final stream = await _openStream(release.apkUrl);
      await for (final chunk in stream) {
        sink.add(chunk);
        hashSink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, null);
      }
      await sink.flush();
      await sink.close();
      hashSink.close();
    } catch (e) {
      try {
        await sink.close();
      } catch (_) {}
      if (await file.exists()) {
        try {
          await file.delete();
        } catch (_) {}
      }
      if (e is UpdateException) rethrow;
      throw UpdateException('Download failed: $e');
    }
    final actual = collector.value?.toString().toLowerCase() ?? '';
    if (actual.length != 64 || !constantTimeEquals(actual, expected)) {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
      throw const UpdateException(
        'SHA-256 checksum mismatch — download rejected and deleted.',
      );
    }
    return DownloadedUpdate(file: file, sha256Hex: actual);
  }

  /// Optional once-per-24h passive check; never runs while breaker is open.
  Future<UpdateCheckResult?> maybePassiveCheck({
    SharedPreferences? prefs,
    DateTime Function()? clock,
    String currentVersion = kCurrentAppVersion,
  }) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    if (breaker.isOpen) return null;
    final now = (clock ?? DateTime.now)().millisecondsSinceEpoch;
    final last = p.getInt(kUpdatePassivePrefsKey) ?? 0;
    if (last > 0 && now - last < kUpdatePassiveInterval.inMilliseconds) {
      return null;
    }
    await p.setInt(kUpdatePassivePrefsKey, now);
    try {
      return await checkForUpdate(currentVersion: currentVersion);
    } on Object {
      return null;
    }
  }
}

/// Thin MethodChannel wrapper around the Kotlin PackageInstaller bridge.
class ApkInstaller {
  ApkInstaller({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('gitchat/apk_installer');

  final MethodChannel _channel;

  Future<bool> canInstall() async {
    try {
      final result = await _channel.invokeMethod<bool>('canInstall');
      return result ?? false;
    } on Object {
      return false;
    }
  }

  Future<void> openInstallSettings() async {
    try {
      await _channel.invokeMethod<bool>('openInstallSettings');
    } on Object {
      // Platform unavailable (tests/non-Android): ignore.
    }
  }

  Future<String> installApk({
    required String path,
    required String packageName,
  }) async {
    final result = await _channel.invokeMethod<String>('installApk', {
      'path': path,
      'packageName': packageName,
    });
    return result ?? 'unknown';
  }
}
