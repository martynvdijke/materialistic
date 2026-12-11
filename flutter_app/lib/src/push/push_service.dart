import 'dart:async';

import 'package:flutter/foundation.dart';

/// A message FCM delivered while the app was in the foreground, reduced to
/// what a banner needs. The `data` map is kept for a future deep-link route.
@immutable
class PushMessage {
  const PushMessage({
    required this.title,
    required this.body,
    this.data = const {},
  });

  final String title;
  final String body;
  final Map<String, String> data;
}

/// The slice of `FirebaseMessaging` the app uses. Keeping it behind an
/// interface means widget and unit tests never initialise the plugin.
abstract class PushMessaging {
  /// Shows the Android notification prompt. Returns whether notifications are
  /// now allowed. Called only from a deliberate opt-in, never on launch.
  Future<bool> requestPermission();

  /// Whether notifications are already allowed, without prompting.
  Future<bool> hasPermission();

  Future<String?> getToken();
  Stream<String> get onTokenRefresh;
  Stream<PushMessage> get onMessage;
}

/// Seam for a future device-registration backend.
///
/// Materialistic talks straight to the Hacker News API and has no backend of
/// its own, so nothing accepts an FCM token today. [NoopPushTokenRegistrar] is
/// the default: it logs the token once and drops it. When a service appears,
/// implement this interface and pass it to [PushService.attach]; no call site
/// outside this directory should need to change.
///
/// TODO(push): replace with an implementation that POSTs `token` to the
/// registration endpoint and DELETEs it on sign-out.
abstract class PushTokenRegistrar {
  Future<void> register(String token);
  Future<void> unregister(String token);
}

/// Default registrar used until a backend exists. Logs in debug builds only.
class NoopPushTokenRegistrar implements PushTokenRegistrar {
  const NoopPushTokenRegistrar();

  @override
  Future<void> register(String token) async {
    // Not an error: there is nowhere to send the token yet.
    if (kDebugMode) {
      debugPrint('Push: token available (no backend to register it with)');
    }
  }

  @override
  Future<void> unregister(String token) async {}
}

/// App-wide handle to native push. It stays inert until Firebase messaging is
/// attached, so a build without FCM defines behaves exactly like before.
class PushService {
  PushService();

  static final PushService instance = PushService();

  final StreamController<PushMessage> _messages =
      StreamController<PushMessage>.broadcast();

  PushMessaging? _messaging;
  PushTokenRegistrar _registrar = const NoopPushTokenRegistrar();
  StreamSubscription<PushMessage>? _messageSub;
  StreamSubscription<String>? _tokenSub;
  String? _token;

  /// Whether Firebase messaging was initialised in this build.
  bool get enabled => _messaging != null;

  /// The most recent FCM token, or null when push is disabled or not allowed.
  String? get token => _token;

  /// Foreground messages. The stream exists even when push is disabled.
  Stream<PushMessage> get onForegroundMessage => _messages.stream;

  /// Wires a messaging implementation into the app. Called once from
  /// [initialisePush] after `Firebase.initializeApp` succeeds.
  Future<void> attach(
    PushMessaging messaging, {
    PushTokenRegistrar? registrar,
  }) async {
    if (registrar != null) _registrar = registrar;
    _messaging = messaging;
    _messageSub ??= messaging.onMessage.listen((message) {
      if (!_messages.isClosed) _messages.add(message);
    });
    _tokenSub ??= messaging.onTokenRefresh.listen(_onTokenRefresh);
    await _registerIfPermitted();
  }

  /// Registers the current token without ever prompting. A permission dialog
  /// at launch is both a Play policy problem and poor UX; [requestPermission]
  /// exists for a settings toggle to call after a user action.
  Future<void> _registerIfPermitted() async {
    final messaging = _messaging;
    if (messaging == null) return;
    try {
      if (!await messaging.hasPermission()) return;
      final token = (await messaging.getToken())?.trim();
      if (token == null || token.isEmpty) return;
      _token = token;
      await _registrar.register(token);
    } catch (error) {
      // A missing Play Services install or a transient plugin failure must
      // never affect the app.
      debugPrint('Push: registration skipped: $error');
    }
  }

  void _onTokenRefresh(String token) {
    if (token.isEmpty) return;
    _token = token;
    unawaited(_registrar.register(token));
  }

  /// Asks Android for notification permission. Returns false when push is not
  /// configured in this build, so callers can keep a switch off.
  Future<bool> requestPermission() async {
    final messaging = _messaging;
    if (messaging == null) return false;
    try {
      final granted = await messaging.requestPermission();
      if (granted) await _registerIfPermitted();
      return granted;
    } catch (error) {
      debugPrint('Push: permission request failed: $error');
      return false;
    }
  }

  Future<void> dispose() async {
    await _messageSub?.cancel();
    await _tokenSub?.cancel();
    _messageSub = null;
    _tokenSub = null;
    _messaging = null;
    await _messages.close();
  }
}
