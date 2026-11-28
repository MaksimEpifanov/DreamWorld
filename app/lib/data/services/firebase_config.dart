import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart';

/// Настройки проекта Firebase.
///
/// Значения передаются через `--dart-define` / `--dart-define-from-file`.
/// Пока обязательные поля пустые, приложение работает в мок-режиме без сети.
class FirebaseConfig {
  const FirebaseConfig._();

  static const String projectId =
      String.fromEnvironment('FIREBASE_PROJECT_ID');
  static const String apiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const String authDomain =
      String.fromEnvironment('FIREBASE_AUTH_DOMAIN');
  static const String storageBucket =
      String.fromEnvironment('FIREBASE_STORAGE_BUCKET');
  static const String messagingSenderId =
      String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');

  /// Ключ Android-приложения из Firebase Console / `google-services.json`.
  static const String androidApiKey =
      String.fromEnvironment('FIREBASE_ANDROID_API_KEY');
  static const String androidAppId =
      String.fromEnvironment('FIREBASE_ANDROID_APP_ID');
  static const String webAppId = String.fromEnvironment('FIREBASE_WEB_APP_ID');
  static const String iosAppId = String.fromEnvironment('FIREBASE_IOS_APP_ID');
  static const String iosBundleId =
      String.fromEnvironment('FIREBASE_IOS_BUNDLE_ID');

  /// Ключ reCAPTCHA v3 для Firebase App Check на Web.
  /// Оставь пустым, если App Check для Web ещё не настроен в Firebase Console.
  static const String webRecaptchaSiteKey =
      String.fromEnvironment('FIREBASE_WEB_RECAPTCHA_SITE_KEY');

  /// Настроен ли Firebase для текущей платформы.
  static bool get isConfigured => currentPlatform != null;

  /// Параметры Firebase для текущей платформы или `null`, если их нет.
  static FirebaseOptions? get currentPlatform {
    if (kIsWeb) return web;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      default:
        return null;
    }
  }

  static FirebaseOptions? get web =>
      _options(appId: webAppId, authDomain: authDomain);

  static FirebaseOptions? get android =>
      _options(appId: androidAppId, platformApiKey: androidApiKey);

  static FirebaseOptions? get ios =>
      _options(appId: iosAppId, iosBundleId: iosBundleId);

  static FirebaseOptions? _options({
    required String appId,
    String? authDomain,
    String? iosBundleId,
    String? platformApiKey,
  }) {
    final String key = platformApiKey ?? apiKey;
    if (key.isEmpty ||
        projectId.isEmpty ||
        messagingSenderId.isEmpty ||
        appId.isEmpty) {
      return null;
    }
    return FirebaseOptions(
      apiKey: key,
      appId: appId,
      messagingSenderId: messagingSenderId,
      projectId: projectId,
      authDomain: authDomain?.isEmpty ?? true ? null : authDomain,
      storageBucket: storageBucket.isEmpty ? null : storageBucket,
      iosBundleId: iosBundleId,
    );
  }
}
