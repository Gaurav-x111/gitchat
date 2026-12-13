// apps/client/lib/core/network/doh_http_adapter.dart
/// Conditional entry point: real `dart:io` DoH adapter on native/desktop,
/// no-op stub on web.
library;

export 'doh_http_adapter_stub.dart'
    if (dart.library.io) 'doh_http_adapter_io.dart';
