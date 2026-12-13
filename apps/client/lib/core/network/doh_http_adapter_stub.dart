// apps/client/lib/core/network/doh_http_adapter_stub.dart
/// Non-`dart:io` (web) fallback: no custom connection factory, no probe.
library;

import 'package:dio/dio.dart';

import 'doh_resolver.dart';

HttpClientAdapter? createDohAwareAdapter(DohResolver resolver) => null;

DohJsonFetcher defaultDohJsonFetcher() => (_) async => null;

/// Unknown on web (the browser owns DNS); callers fall back to heuristics.
Future<bool?> probeInternetViaDoh() async => null;
