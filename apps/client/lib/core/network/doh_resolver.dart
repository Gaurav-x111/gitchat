// apps/client/lib/core/network/doh_resolver.dart
/// DNS-over-HTTPS (DoH) resolution for `*.workers.dev` hosts.
///
/// Some mobile ISPs (and captive/slow mobile resolvers) block or fail DNS
/// lookups for `*.workers.dev`, so the app can never even open a TLS
/// connection to the Worker. When the system resolver fails, resolve the
/// hostname over DoH by IP-literal endpoints (which need no DNS at all):
/// Cloudflare first, Google second, cache the resulting Cloudflare edge
/// IPv4 address(es) in memory, and let the HTTP transport connect to the
/// IP while keeping the original hostname as TLS SNI (see
/// `doh_http_adapter_io.dart`).
library;

import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Fetches and decodes a DoH JSON response. Implemented with `dart:io` in
/// `doh_http_adapter_io.dart`; injectable so tests never touch the network.
typedef DohJsonFetcher = Future<Map<String, dynamic>?> Function(Uri uri);

class DohResolver {
  DohResolver({
    this.fetcher,
    this.cacheTtl = const Duration(minutes: 10),
  });

  final DohJsonFetcher? fetcher;
  final Duration cacheTtl;

  final Map<String, _CacheEntry> _cache = {};

  SharedPreferences? _prefs;

  static const String prefsKey = 'doh_ip_cache_v1';

  /// Attach SharedPreferences persistence: seeds the in-memory cache from
  /// the persisted (unexpired) entries synchronously, and persists every
  /// fresh resolution afterwards. Restarted apps then pay 0ms DNS for
  /// `*.workers.dev` hosts within the TTL window.
  void attachPersistence(SharedPreferences prefs) {
    _prefs = prefs;
    loadPersistedCache(prefs);
  }

  void loadPersistedCache(SharedPreferences prefs) {
    try {
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final now = DateTime.now();
      for (final entry in decoded.entries) {
        if (entry.value is! Map) continue;
        final value = (entry.key as Object).toString();
        final map = (entry.value as Map).cast<String, dynamic>();
        final ips = (map['ips'] as List?)
            ?.map((e) => e.toString())
            .where(isValidIpv4)
            .toList();
        final expiresMs = (map['expiresAt'] as num?)?.toInt() ?? 0;
        if (ips == null || ips.isEmpty || expiresMs <= 0) continue;
        final expiresAt = DateTime.fromMillisecondsSinceEpoch(expiresMs);
        if (!now.isBefore(expiresAt)) continue;
        _cache[value.toLowerCase()] = _CacheEntry(ips, expiresAt);
      }
    } on Object {
      // Corrupt/stale persisted cache: fall through to live resolution.
    }
  }

  void _persistCache() {
    final prefs = _prefs;
    if (prefs == null) return;
    try {
      final now = DateTime.now();
      final out = <String, dynamic>{};
      for (final entry in _cache.entries) {
        if (!now.isBefore(entry.value.expiresAt)) continue;
        out[entry.key] = <String, dynamic>{
          'ips': entry.value.ips,
          'expiresAt': entry.value.expiresAt.millisecondsSinceEpoch,
        };
      }
      unawaited(prefs.setString(prefsKey, jsonEncode(out)));
    } on Object {
      // Persistence is best-effort; the in-memory cache still applies.
    }
  }

  static const String cloudflareDohBase = 'https://1.1.1.1/dns-query';
  static const String googleDohBase = 'https://8.8.8.8/resolve';

  static Uri cloudflareUriFor(String host) => Uri.parse(
        '$cloudflareDohBase?name=${Uri.encodeQueryComponent(host)}&type=A',
      );

  static Uri googleUriFor(String host) => Uri.parse(
        '$googleDohBase?name=${Uri.encodeQueryComponent(host)}&type=A',
      );

  /// True for `*.workers.dev` hostnames (the blocked-by-some-ISPs suffix).
  static bool isWorkersDevHost(String host) {
    final h = host.toLowerCase();
    return h == 'workers.dev' || h.endsWith('.workers.dev');
  }

  /// Extracts IPv4 addresses (type 1 / A records) from a Cloudflare or
  /// Google DoH JSON payload. Both providers use an `Answer` list whose
  /// entries carry `type` and `data`; be liberal about casing/nulls so a
  /// malformed payload simply yields an empty list instead of throwing.
  static List<String> extractIpv4List(Map<String, dynamic>? json) {
    if (json == null) return const <String>[];
    final raw = json['Answer'] ?? json['answer'];
    if (raw is! List) return const <String>[];
    final ips = <String>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final type = entry['type'];
      if (type != null && type != 1) continue;
      final data = entry['data']?.toString().trim() ?? '';
      if (isValidIpv4(data) && !ips.contains(data)) ips.add(data);
    }
    return ips;
  }

  /// First A-record IPv4 in a DoH JSON payload, or null.
  static String? extractIpv4(Map<String, dynamic>? json) {
    final ips = extractIpv4List(json);
    return ips.isEmpty ? null : ips.first;
  }

  static bool isValidIpv4(String value) {
    final parts = value.split('.');
    if (parts.length != 4) return false;
    for (final part in parts) {
      if (part.isEmpty || part.length > 3) return false;
      final n = int.tryParse(part);
      if (n == null || n < 0 || n > 255) return false;
      // Reject leading zeros ("010") which some parsers read as octal.
      if (part.length > 1 && part.startsWith('0')) return false;
    }
    return true;
  }

  /// Unexpired cached addresses for [host] (empty when none/stale).
  List<String> cachedIpv4List(String host) {
    final entry = _cache[host.toLowerCase()];
    if (entry == null) return const <String>[];
    if (DateTime.now().isAfter(entry.expiresAt)) {
      _cache.remove(host.toLowerCase());
      return const <String>[];
    }
    return entry.ips;
  }

  String? cachedIpv4(String host) {
    final ips = cachedIpv4List(host);
    return ips.isEmpty ? null : ips.first;
  }

  void clearCache([String? host]) {
    if (host == null) {
      _cache.clear();
    } else {
      _cache.remove(host.toLowerCase());
    }
  }

  /// Resolve [host] via Cloudflare DoH, falling back to Google DoH.
  /// Results are cached for [cacheTtl]. Returns an empty list when no
  /// fetcher is configured (web) or every endpoint fails — callers then
  /// fall back to the system resolver.
  Future<List<String>> resolveAll(String host) async {
    final cached = cachedIpv4List(host);
    if (cached.isNotEmpty) return cached;
    final fetch = fetcher;
    if (fetch == null) return const <String>[];
    for (final uri in [cloudflareUriFor(host), googleUriFor(host)]) {
      try {
        final ips = extractIpv4List(await fetch(uri));
        if (ips.isNotEmpty) {
          _cache[host.toLowerCase()] = _CacheEntry(
            ips,
            DateTime.now().add(cacheTtl),
          );
          _persistCache();
          return ips;
        }
      } on Object {
        // Try the next DoH endpoint.
      }
    }
    return const <String>[];
  }

  Future<String?> resolve(String host) async {
    final ips = await resolveAll(host);
    return ips.isEmpty ? null : ips.first;
  }
}

class _CacheEntry {
  const _CacheEntry(this.ips, this.expiresAt);
  final List<String> ips;
  final DateTime expiresAt;
}
