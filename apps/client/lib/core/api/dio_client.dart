// apps/client/lib/core/api/dio_client.dart
import 'dart:async';

import 'package:dio/dio.dart';

import '../network/doh_http_adapter.dart';
import '../network/doh_resolver.dart';
import '../network/network_diagnostics.dart';

export '../network/network_diagnostics.dart'
    show formatLoginError, classifyNetworkFailure, NetworkFailureKind;

DohResolver createDefaultDohResolver() =>
    DohResolver(fetcher: defaultDohJsonFetcher());

/// Thin, testable wrapper around Dio.
///
/// Every request carries the dev/mock `X-User-Id` header so the Worker can
/// identify the caller without a real JWT in Phase 2. When a real access token
/// is present it is sent as a Bearer token as well.
class DioClient {
  DioClient({
    required String baseUrl,
    Dio? dio,
    String? token,
    String? username,
    this.tokenResolver,
    this.usernameResolver,
    this.dohResolver,
    HttpClientAdapter? httpClientAdapter,
    this.retryDelay = const Duration(milliseconds: 1500),
  })  : baseUrl = baseUrl,
        _dio = dio ?? Dio(),
        _token = token,
        _username = username {
    _dio.options
      ..baseUrl = baseUrl
      // 25s connect tolerates slow mobile radios negotiating TLS to a
      // cold Worker (was 10s — spurious connectTimeouts on 3G/4G).
      ..connectTimeout = const Duration(seconds: 25)
      // 30s tolerates mobile jitter + Worker cold starts (comment POST
      // previously surfaced spurious 15s receiveTimeouts).
      ..sendTimeout = const Duration(seconds: 30)
      ..receiveTimeout = const Duration(seconds: 30)
      ..headers = {'Content-Type': 'application/json'};

    // DoH fallback for *.workers.dev (native only; null on web). An
    // explicitly injected Dio keeps its own adapter (used by tests);
    // pass httpClientAdapter to override either way.
    final adapter = httpClientAdapter ??
        (dio == null ? createDohAwareAdapter(_resolver) : null);
    if (adapter != null) _dio.httpClientAdapter = adapter;

    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          // Prefer the AuthNotifier-managed in-memory credentials; fall
          // back to the persisted session resolvers so Explore (and every
          // other) mutation never goes out without the Bearer JWT just
          // because AuthNotifier has not run yet.
          final token = (_token?.isNotEmpty ?? false)
              ? _token
              : tokenResolver?.call();
          final username = (_username?.isNotEmpty ?? false)
              ? _username
              : usernameResolver?.call();
          if (token != null && token.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $token';
          } else {
            options.headers.remove('Authorization');
          }
          if (username != null && username.isNotEmpty) {
            options.headers['X-User-Id'] = username;
          } else {
            options.headers.remove('X-User-Id');
          }
          handler.next(options);
        },
        onError: (error, handler) async {
          // Single automatic retry (1.5s backoff) for transient mobile
          // failures on idempotent GETs and /auth/* exchanges.
          if (isRetryable(error)) {
            try {
              await Future<void>.delayed(retryDelay);
              error.requestOptions.extra[_retriedKey] = true;
              final response = await _dio.fetch<dynamic>(error.requestOptions);
              handler.resolve(response);
              return;
            } on DioException catch (retryError) {
              handler.next(retryError);
              return;
            } on Object {
              handler.next(error);
              return;
            }
          }
          _notifyUnauthorized(error);
          handler.next(error);
        },
      ),
    );
  }

  /// Invoked when gitchat-server answers 401 to an authenticated request.
  /// Wired by AuthNotifier to expire the local session.
  void Function()? onUnauthorized;

  String baseUrl;
  final Dio _dio;
  String? _token;
  String? _username;

  /// DoH resolver backing the transport fallback (injectable for tests).
  final DohResolver? dohResolver;
  DohResolver get _resolver => dohResolver ?? createDefaultDohResolver();

  /// Backoff before the single automatic retry.
  final Duration retryDelay;

  static const String _retriedKey = '__gitchatRetried';

  /// Expired/mismatched JWT: let the session owner clear the stale token
  /// and route to sign-in instead of surfacing raw 401 walls.
  /// Login-exchange routes are exempt (no session exists yet).
  void _notifyUnauthorized(DioException error) {
    final path = error.requestOptions.path;
    final isLoginRoute =
        path.contains('/auth/github') || path.contains('/auth/dev');
    if (error.response?.statusCode == 401 && !isLoginRoute) {
      onUnauthorized?.call();
    }
  }

  /// One retry only, only for connectionTimeout/connectionError, only
  /// for idempotent GETs and `/auth/*` requests, and only when the body
  /// can be replayed (not a stream/FormData, which are single-use).
  static bool isRetryableRequest(DioException error) {
    final options = error.requestOptions;
    if (options.extra[_retriedKey] == true) return false;
    if (error.type != DioExceptionType.connectionTimeout &&
        error.type != DioExceptionType.connectionError) {
      return false;
    }
    final data = options.data;
    if (data is Stream || data is FormData) return false;
    final method = options.method.toUpperCase();
    final path = options.path;
    return method == 'GET' || path.contains('/auth/');
  }

  bool isRetryable(DioException error) => isRetryableRequest(error);

  /// Repoint this client at [url] in place (login-screen Server URL
  /// override). Existing interceptors/credentials are kept.
  void setBaseUrl(String url) {
    baseUrl = url;
    _dio.options.baseUrl = url;
  }

  /// Last-resort session lookup (persisted JWT), consulted on every
  /// request when no in-memory token is set.
  final String? Function()? tokenResolver;
  final String? Function()? usernameResolver;

  Dio get raw => _dio;

  String? get currentUsername => _username;

  /// Update session credentials in place. A single interceptor reads these
  /// fields on every request, so no interceptors accumulate across logins.
  void setCredentials({String? token, String? username}) {
    _token = (token == null || token.isEmpty) ? null : token;
    _username = (username == null || username.isEmpty) ? null : username;
  }

  Future<Response<T>> get<T>(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) =>
      _dio.get<T>(path, queryParameters: queryParameters);

  Future<Response<T>> post<T>(String path, {Object? data}) =>
      _dio.post<T>(path, data: data);

  Future<Response<T>> put<T>(String path, {Object? data}) =>
      _dio.put<T>(path, data: data);

  Future<Response<T>> patch<T>(String path, {Object? data}) =>
      _dio.patch<T>(path, data: data);

  Future<Response<T>> delete<T>(String path, {Object? data}) =>
      _dio.delete<T>(path, data: data);

  void dispose() => _dio.close();
}

/// Stable error message for snackbars / inline error states.
String describeApiError(Object error) {
  if (error is DioException) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'Request timed out. Check your connection and try again.';
      case DioExceptionType.connectionError:
        return classifyNetworkFailure(error).message;
      case DioExceptionType.badResponse:
        final status = error.response?.statusCode;
        if (status == 401) {
          return 'Session expired — please sign in again';
        }
        final data = error.response?.data;
        if (data is Map) {
          final serverMessage = data['error'] ?? data['message'];
          if (serverMessage is String && serverMessage.isNotEmpty) {
            return serverMessage;
          }
        }
        return 'Server error${status == null ? '' : ' ($status)'}.';
      default:
        return error.message ?? 'Something went wrong.';
    }
  }
  return error.toString();
}
