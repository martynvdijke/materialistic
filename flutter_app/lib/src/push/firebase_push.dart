import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'push_service.dart';

/// Background isolate entry point. Notification payloads are rendered by the
/// system tray; data payloads still need a registered handler or they are
/// dropped, so this intentionally does nothing else.
@pragma('vm:entry-point')
Future<void> materialisticBackgroundPushHandler(RemoteMessage message) async {}

/// Firebase client configuration supplied at build time through
/// `--dart-define`, exactly like `TelemetryConfig`. There is no backend to
/// fetch options from and no `google-services.json` is used.
class FirebasePushConfig {
  const FirebasePushConfig({
    required this.apiKey,
    required this.appId,
    required this.messagingSenderId,
    required this.projectId,
    this.storageBucket = '',
  });

  final String apiKey;
  final String appId;
  final String messagingSenderId;
  final String projectId;
  final String storageBucket;

  bool get hasStorageBucket => storageBucket.isNotEmpty;

  /// Returns `null` when a required define is missing or blank, which is the
  /// signal to skip Firebase entirely. [storageBucket] is optional.
  static FirebasePushConfig? fromDefines({
    String apiKey = const String.fromEnvironment('FCM_API_KEY'),
    String appId = const String.fromEnvironment('FCM_APP_ID'),
    String messagingSenderId = const String.fromEnvironment(
      'FCM_MESSAGING_SENDER_ID',
    ),
    String projectId = const String.fromEnvironment('FCM_PROJECT_ID'),
    String storageBucket = const String.fromEnvironment('FCM_STORAGE_BUCKET'),
  }) {
    final key = apiKey.trim();
    final app = appId.trim();
    final sender = messagingSenderId.trim();
    final project = projectId.trim();
    if (key.isEmpty || app.isEmpty || sender.isEmpty || project.isEmpty) {
      return null;
    }
    return FirebasePushConfig(
      apiKey: key,
      appId: app,
      messagingSenderId: sender,
      projectId: project,
      storageBucket: storageBucket.trim(),
    );
  }
}

/// Initialises Firebase when all FCM defines are present. Missing config or a
/// failed initialisation leaves push disabled without affecting the app.
///
/// This Dart-only path keeps delivery working while the process is alive. A
/// push that cold-starts a force-stopped app reaches the native FCM service
/// before this runs, so guaranteed cold-start delivery would need a build-time
/// `google-services.json`; see `docs/fcm.md`.
Future<void> initialisePush() async {
  final config = FirebasePushConfig.fromDefines();
  if (config == null) {
    debugPrint('Push disabled: FCM --dart-define values are not set');
    return;
  }
  try {
    await Firebase.initializeApp(options: _options(config));
    FirebaseMessaging.onBackgroundMessage(materialisticBackgroundPushHandler);
    await PushService.instance.attach(
      _FirebasePushMessaging(FirebaseMessaging.instance),
    );
  } catch (error) {
    debugPrint('Push disabled: $error');
  }
}

FirebaseOptions _options(FirebasePushConfig config) => FirebaseOptions(
  apiKey: config.apiKey,
  appId: config.appId,
  messagingSenderId: config.messagingSenderId,
  projectId: config.projectId,
  storageBucket: config.hasStorageBucket ? config.storageBucket : null,
);

class _FirebasePushMessaging implements PushMessaging {
  _FirebasePushMessaging(this._messaging);

  final FirebaseMessaging _messaging;

  @override
  Future<bool> requestPermission() async {
    final settings = await _messaging.requestPermission();
    return _granted(settings.authorizationStatus);
  }

  @override
  Future<bool> hasPermission() async {
    final settings = await _messaging.getNotificationSettings();
    return _granted(settings.authorizationStatus);
  }

  static bool _granted(AuthorizationStatus status) =>
      status == AuthorizationStatus.authorized ||
      status == AuthorizationStatus.provisional;

  @override
  Future<String?> getToken() =>
      // firebase_messaging 17 deprecates this in favour of register(), but
      // register() only reports through onRegistered. Keep the token API and
      // its refresh stream until a registration backend defines its needs.
      // ignore: deprecated_member_use
      _messaging.getToken();

  @override
  Stream<String> get onTokenRefresh =>
      // ignore: deprecated_member_use
      _messaging.onTokenRefresh;

  @override
  Stream<PushMessage> get onMessage =>
      FirebaseMessaging.onMessage.map(_toPushMessage);

  static PushMessage _toPushMessage(RemoteMessage message) {
    final notification = message.notification;
    return PushMessage(
      title: notification?.title ?? '',
      body: notification?.body ?? '',
      data: message.data.map((key, value) => MapEntry(key, '$value')),
    );
  }
}
