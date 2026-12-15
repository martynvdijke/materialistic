import 'dart:async';
import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:path_provider/path_provider.dart';

import '../constants.dart';

/// Error values carried by [AuthResult.error]. The UI maps them to localized
/// messages; raw Dio/network messages are never shown to the user.
class HnAuthErrors {
  static const invalidCredentials = 'Invalid username or password';
  static const network = 'network';
  static const unknown = 'unknown';
}

class HnAuthException implements Exception {
  HnAuthException(this.message);
  final String message;
  @override
  String toString() => message;
}

class AuthResult {
  const AuthResult.success(this.username) : success = true, error = null;
  const AuthResult.failure(this.error) : success = false, username = null;

  final bool success;
  final String? username;
  final String? error;
}

/// Talks to the HTML endpoints that still power Hacker News account actions.
///
/// The password is never persisted. The session cookie that HN sets on login
/// is kept in a [PersistCookieJar] and replayed for every protected action, so
/// only the username needs to survive a restart.
class HnAuthService {
  HnAuthService({Dio? dio, CookieJar? cookieJar}) {
    _dio =
        dio ??
        Dio(
          BaseOptions(
            baseUrl: AppConstants.hnWebUrl,
            connectTimeout: const Duration(seconds: 20),
            receiveTimeout: const Duration(seconds: 20),
            headers: {
              'User-Agent':
                  'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
                  '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36',
            },
            followRedirects: true,
            maxRedirects: 5,
          ),
        );
    _ready = _installCookieJar(cookieJar);
  }

  late final Dio _dio;
  late final Future<void> _ready;
  CookieJar? _jar;

  /// Injected instances (tests) get their jar immediately; the real app gets a
  /// jar persisted under the app support directory.
  Future<void> _installCookieJar(CookieJar? injected) async {
    if (injected != null) {
      _jar = injected;
    } else {
      final support = await getApplicationSupportDirectory();
      final cookieDir = Directory('${support.path}/hn_cookies');
      await cookieDir.create(recursive: true);
      _jar = PersistCookieJar(storage: FileStorage(cookieDir.path));
    }
    _dio.interceptors.add(CookieManager(_jar!));
  }

  Future<void> _ensureReady() => _ready;

  Future<AuthResult> login({
    required String username,
    required String password,
    bool createAccount = false,
    String? email,
  }) async {
    await _ensureReady();
    try {
      final data = <String, dynamic>{
        'acct': username,
        'pw': password,
        if (createAccount) 'creating': 't',
        if (createAccount && email != null && email.isNotEmpty) 'email': email,
        'goto': 'news',
      };
      final response = await _dio.post<String>(
        '/login',
        data: data,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ),
      );
      final body = response.data ?? '';
      final authenticated =
          body.contains('user?id=$username') || body.contains('logout');
      if (!authenticated) {
        return const AuthResult.failure(HnAuthErrors.invalidCredentials);
      }
      return AuthResult.success(username);
    } on DioException catch (error) {
      return AuthResult.failure(
        _isNetworkError(error) ? HnAuthErrors.network : HnAuthErrors.unknown,
      );
    }
  }

  static bool _isNetworkError(DioException error) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
      case DioExceptionType.connectionError:
        return true;
      case DioExceptionType.unknown:
        return error.error is SocketException ||
            error.error is HandshakeException ||
            error.error is TimeoutException;
      case DioExceptionType.badCertificate:
      case DioExceptionType.badResponse:
      case DioExceptionType.cancel:
        return false;
    }
  }

  /// Confirms that the persisted session still belongs to [username] by asking
  /// HN for the front page once.
  ///
  /// Returns `false` only when HN answers with a page that is clearly logged
  /// out. Network and server errors return `true` so an offline start never
  /// signs the user out.
  Future<bool> validateSession(String username) async {
    await _ensureReady();
    try {
      final response = await _dio.get<String>(
        '/news',
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ),
      );
      if (response.statusCode != 200) {
        return true;
      }
      final body = response.data ?? '';
      if (body.contains('user?id=$username')) {
        return true;
      }
      // Only treat it as a rejection when HN explicitly renders the logged-out
      // chrome; an unexpected body (captcha, error page) is inconclusive.
      return !body.contains('logout');
    } on DioException {
      return true;
    }
  }

  Future<void> clearSession() async {
    await _ensureReady();
    await _jar?.deleteAll();
  }

  Future<bool> vote({required int itemId}) async {
    return _postAction('/vote', {
      'id': '$itemId',
      'how': 'up',
      'goto': 'item?id=$itemId',
    });
  }

  Future<bool> comment({required int parentId, required String text}) async {
    return _postAction('/comment', {
      'parent': '$parentId',
      'text': text,
      'goto': 'item?id=$parentId',
    });
  }

  Future<bool> submit({
    required String title,
    String? url,
    String? text,
  }) async {
    await _ensureReady();
    try {
      // Fetch the submit page to obtain the short-lived fnid token. The session
      // cookie carries the login, so no credentials are sent.
      final page = await _dio.post<String>(
        '/submit',
        data: {'goto': 'news'},
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ),
      );
      final body = page.data ?? '';
      final match = RegExp(r'''name=["']fnid["']\s+value=["']([^"']+)''')
          .firstMatch(body);
      final fnid = match?.group(1);
      if (fnid == null) return false;

      final response = await _dio.post<String>(
        '/r',
        data: {
          'fnid': fnid,
          'fnop': 'submit-page',
          'title': title,
          if (url != null && url.isNotEmpty) 'url': url,
          if (text != null && text.isNotEmpty) 'text': text,
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ),
      );
      final result = response.data ?? '';
      return !result.contains('fnid') && !result.contains('unknown');
    } on DioException {
      return false;
    }
  }

  Future<bool> _postAction(String path, Map<String, dynamic> data) async {
    await _ensureReady();
    try {
      final response = await _dio.post<String>(
        path,
        data: data,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ),
      );
      final body = response.data ?? '';
      return response.statusCode == 200 &&
          !body.contains('Unknown user') &&
          !body.contains('bad login') &&
          !body.contains('Bad login');
    } on DioException {
      return false;
    }
  }
}
