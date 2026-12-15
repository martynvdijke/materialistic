import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/providers.dart';
import 'core/router.dart';
import 'core/settings/settings_controller.dart';
import 'core/share_intent.dart';
import 'core/theme/app_theme.dart';
import 'l10n/app_localizations.dart';
import 'src/push/push_service.dart';

class MaterialisticApp extends ConsumerWidget {
  const MaterialisticApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(settingsProvider);
    final settings = controller.settings;
    final themeMode = switch (settings.theme) {
      ThemeStyle.system => ThemeMode.system,
      ThemeStyle.light ||
      ThemeStyle.sepia ||
      ThemeStyle.green ||
      ThemeStyle.solarized =>
        settings.autoDayNight ? ThemeMode.system : ThemeMode.light,
      _ => ThemeMode.dark,
    };

    return MaterialApp.router(
      title: 'Materialistic',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.build(
        style: _lightVariant(settings.theme),
        font: settings.font,
      ),
      darkTheme: AppTheme.build(
        style: _darkVariant(settings.theme),
        font: settings.font,
      ),
      themeMode: themeMode,
      routerConfig: ref.watch(routerProvider),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      onGenerateTitle: (context) => AppLocalizations.of(context).appName,
      builder: (context, child) {
        final media = MediaQuery.of(context);
        final textScaler = _AppTextScaler(
          media.textScaler,
          settings.textSize.scale,
        ).clamp(minScaleFactor: 0.5, maxScaleFactor: 3.0);
        return MediaQuery(
          data: media.copyWith(textScaler: textScaler),
          child: _DeepLinkListener(child: child ?? const SizedBox.shrink()),
        );
      },
    );
  }

  ThemeStyle _lightVariant(ThemeStyle style) => switch (style) {
    ThemeStyle.dark ||
    ThemeStyle.black ||
    ThemeStyle.solarizedDark => ThemeStyle.light,
    _ => style,
  };

  ThemeStyle _darkVariant(ThemeStyle style) => switch (style) {
    ThemeStyle.light || ThemeStyle.sepia || ThemeStyle.green => ThemeStyle.dark,
    ThemeStyle.solarized => ThemeStyle.solarizedDark,
    _ => style,
  };
}

/// Applies the in-app text-size preference on top of the platform text scale.
///
/// The ambient scaler carries the OS accessibility setting (which can be
/// non-linear on recent Android versions); the app preference multiplies it
/// rather than replacing it, so both stay effective.
class _AppTextScaler extends TextScaler {
  const _AppTextScaler(this.ambient, this.appScale);

  final TextScaler ambient;
  final double appScale;

  @override
  double scale(double fontSize) => ambient.scale(fontSize) * appScale;

  // Required by the abstract TextScaler API; kept for compatibility.
  // ignore: deprecated_member_use
  @override
  double get textScaleFactor => ambient.textScaleFactor * appScale;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _AppTextScaler &&
          other.ambient == ambient &&
          other.appScale == appScale;

  @override
  int get hashCode => Object.hash(ambient, appScale);
}

class _DeepLinkListener extends ConsumerStatefulWidget {
  const _DeepLinkListener({required this.child});

  final Widget child;

  @override
  ConsumerState<_DeepLinkListener> createState() => _DeepLinkListenerState();
}

class _DeepLinkListenerState extends ConsumerState<_DeepLinkListener> {
  final _appLinks = AppLinks();
  StreamSubscription<Uri>? _subscription;
  StreamSubscription<PushMessage>? _pushSubscription;

  @override
  void initState() {
    super.initState();
    _appLinks.getInitialLink().then(_handle).catchError((_) {});
    _subscription = _appLinks.uriLinkStream.listen(_handle, onError: (_) {});
    // FCM only renders the system tray when the app is backgrounded; while it
    // is in the foreground the message reaches this stream instead. The stream
    // is inert unless Firebase was configured at build time.
    _pushSubscription = PushService.instance.onForegroundMessage.listen(
      _showPush,
    );
    ShareIntentService.listen(_handleSharedText);
    ShareIntentService.initialText().then((text) {
      if (text != null) _handleSharedText(text);
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _pushSubscription?.cancel();
    super.dispose();
  }

  void _showPush(PushMessage message) {
    if (!mounted) return;
    final text = [
      if (message.title.isNotEmpty) message.title,
      if (message.body.isNotEmpty) message.body,
    ].join('\n');
    if (text.isEmpty) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  void _handle(Uri? uri) {
    if (uri == null || !mounted) return;
    final router = ref.read(routerProvider);

    if (uri.host == 'news.ycombinator.com' && uri.path == '/item') {
      final id = uri.queryParameters['id'];
      if (id != null) router.push('/item/$id');
      return;
    }
    if (uri.host == 'news.ycombinator.com' && uri.path == '/user') {
      final id = uri.queryParameters['id'];
      if (id != null) router.push('/user/$id');
      return;
    }
    if (uri.scheme == 'materialistic') {
      if (uri.host == 'item' && uri.pathSegments.isNotEmpty) {
        router.push('/item/${uri.pathSegments.first}');
      } else if (uri.host == 'user' && uri.pathSegments.isNotEmpty) {
        router.push('/user/${uri.pathSegments.first}');
      }
    }
  }

  void _handleSharedText(String raw) {
    if (!mounted) return;
    final shared = ShareIntentService.parse(raw);
    final params = <String, String>{
      if (shared.url != null) 'url': shared.url!,
      if (shared.text != null) 'text': shared.text!,
      if (shared.title != null) 'title': shared.title!,
    };
    if (params.isEmpty) return;
    final location = Uri(path: '/submit', queryParameters: params).toString();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(routerProvider).push(location);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
