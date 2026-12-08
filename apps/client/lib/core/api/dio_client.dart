// apps/client/lib/core/api/dio_client.dart
import 'package:dio/dio.dart';

/// Thin, testable wrapper around Dio.
///
/// Every request carries the dev/mock `X-User-Id` header so the Worker can
/// identify the caller without a real JWT in Phase 2. When a real access token
/// is present it is sent as a Bearer token as well.
class DioClient {
  DioClient({
    required this.baseUrl,
    Dio? dio,
    String? token,
    String? username,
  })  : _dio = dio ?? Dio(),
        _token = token,
        _username = username {
    _dio.options
      ..baseUrl = baseUrl
      ..connectTimeout = const Duration(seconds: 10)
      ..receiveTimeout = const Duration(seconds: 15)
      ..headers = {'Content-Type': 'application/json'};

    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final token = _token;
          final username = _username;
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
      ),
    );
  }

  final String baseUrl;
  final Dio _dio;
  String? _token;
  String? _username;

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
        return 'Cannot reach the server at ${error.requestOptions.baseUrl}.';
      case DioExceptionType.badResponse:
        final status = error.response?.statusCode;
        return 'Server error${status == null ? '' : ' ($status)'}.';
      default:
        return error.message ?? 'Something went wrong.';
    }
  }
  return error.toString();
}
