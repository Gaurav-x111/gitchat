// apps/client/lib/core/network/doh_http_adapter_io.dart
/// `dart:io` transport: system DNS first, DoH fallback for `*.workers.dev`.
///
/// Wired as Dio's `IOHttpClientAdapter.createHttpClient`, setting
/// `HttpClient.connectionFactory`. On every new connection to a
/// `*.workers.dev` host the factory:
///   1. prefers a previously DoH-resolved (cached) Cloudflare edge IP;
///   2. otherwise tries the system resolver (short timeout) — healthy
///      networks never pay for DoH;
///   3. on `SocketException` (Failed host lookup / refused / timeout),
///      resolves the name via Cloudflare DoH (`1.1.1.1`), then Google
///      (`8.8.8.8`), caches the IPv4 result, opens a plain socket to the
///      IP, and upgrades it with `SecureSocket.secure(..., host:)` so
///      TLS SNI and certificate verification still name the original
///      `*.workers.dev` hostname (e.g.
///      `gitchat-server.080bei018.workers.dev`).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'doh_resolver.dart';

/// How long the system-DNS attempt may take before falling back to DoH.
/// Keeps a hung mobile resolver from eating the whole connect timeout.
const Duration kSystemDnsAttemptTimeout = Duration(seconds: 8);

/// Default DoH fetcher: a plain `HttpClient` pinned DIRECT (IP-literal
/// endpoints need no DNS, and must not recurse into our factory) sending
/// `Accept: application/dns-json`.
DohJsonFetcher defaultDohJsonFetcher() {
  return (Uri uri) async {
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    client.connectionTimeout = const Duration(seconds: 8);
    client.idleTimeout = const Duration(seconds: 3);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/dns-json');
      final response =
          await request.close().timeout(const Duration(seconds: 8));
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200 || body.isEmpty) return null;
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic>
          ? decoded
          : decoded is Map
              ? Map<String, dynamic>.from(decoded)
              : null;
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  };
}

/// True when `https://1.1.1.1` answers at all — i.e. the device has a
/// working route to the internet, so a workers.dev failure is a DNS/ISP
/// block rather than being offline.
Future<bool?> probeInternetViaDoh() async {
  final fetch = defaultDohJsonFetcher();
  final json = await fetch(DohResolver.cloudflareUriFor('workers.dev'));
  return json != null;
}

HttpClientAdapter? createDohAwareAdapter(
  DohResolver resolver, {
  Duration systemTimeout = kSystemDnsAttemptTimeout,
}) {
  return IOHttpClientAdapter(
    createHttpClient: () {
      final client = HttpClient();
      // Connection pooling: keep idle sockets reusable across requests
      // instead of paying a fresh TCP+TLS handshake per API call.
      client.idleTimeout = const Duration(seconds: 15);
      client.maxConnectionsPerHost = 6;
      client.connectionFactory = (url, proxyHost, proxyPort) =>
          _connectionFactory(url, proxyHost, proxyPort, resolver, systemTimeout);
      return client;
    },
  );
}

Future<ConnectionTask<Socket>> _connectionFactory(
  Uri url,
  String? proxyHost,
  int? proxyPort,
  DohResolver resolver,
  Duration systemTimeout,
) async {
  // Proxied: plain socket to the proxy; HttpClient builds the tunnel
  // (and the inner TLS) itself. Nothing for DoH to do here.
  if (proxyHost != null && proxyPort != null) {
    return Socket.startConnect(proxyHost, proxyPort);
  }
  final host = url.host;
  final port = url.port;
  final secure = url.scheme == 'https';

  // Tracks the in-flight plain-socket task so HttpClient's timeout
  // cancellation reaches the underlying connect attempt.
  ConnectionTask<Socket>? innerTask;
  Future<Socket> connectTo(String address) async {
    final task = await Socket.startConnect(address, port);
    innerTask = task;
    final raw = await task.socket;
    if (!secure) return raw;
    // SNI + certificate name stay the original hostname even when
    // `address` is a DoH-resolved IP literal.
    return SecureSocket.secure(raw, host: host);
  }

  ConnectionTask<Socket> taskFrom(Future<Socket> future) =>
      ConnectionTask.fromSocket<Socket>(future, () => innerTask?.cancel());

  if (!DohResolver.isWorkersDevHost(host)) {
    return taskFrom(connectTo(host));
  }
  return taskFrom(
    _connectWorkersDev(host, connectTo, resolver, systemTimeout),
  );
}

Future<Socket> _connectWorkersDev(
  String host,
  Future<Socket> Function(String address) connectTo,
  DohResolver resolver,
  Duration systemTimeout,
) async {
  // 1. Cached DoH edge IP from an earlier fallback.
  final cached = resolver.cachedIpv4List(host);
  if (cached.isNotEmpty) {
    for (final ip in cached) {
      try {
        return await connectTo(ip);
      } on Object {
        continue;
      }
    }
    resolver.clearCache(host); // stale — re-resolve below
  }

  // 2. System resolver (healthy networks stop here).
  try {
    return await connectTo(host).timeout(systemTimeout);
  } on Object {
    // Failed host lookup / refused / timed out: fall through to DoH.
  }

  // 3. DoH via IP literals, SNI preserved by connectTo.
  final ips = await resolver.resolveAll(host);
  for (final ip in ips) {
    try {
      return await connectTo(ip);
    } on Object {
      continue;
    }
  }

  // 4. Last resort: let the system attempt surface its real error.
  return connectTo(host);
}
