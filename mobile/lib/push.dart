import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'api.dart';
import 'ui.dart';

/// Firebase is initialized only after an explicit opt-in on a configured build.
class ReminderPush {
  static StreamSubscription<String>? _refresh;
  static StreamSubscription<RemoteMessage>? _foreground;
  static SankofaApi? _api;
  static VoidCallback? _sessionListener;
  static bool _busy = false;

  static Future<void> enable(BuildContext c, SankofaApi api) async {
    if (_busy) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      throw ApiException(
          'Phone alerts are currently supported on Android builds.');
    }
    const key = String.fromEnvironment('FIREBASE_API_KEY');
    const appId = String.fromEnvironment('FIREBASE_APP_ID');
    const sender = String.fromEnvironment('FIREBASE_SENDER_ID');
    const project = String.fromEnvironment('FIREBASE_PROJECT_ID');
    if ([key, appId, sender, project].any((v) => v.isEmpty)) {
      throw ApiException(
          'This build has no notification service configured yet.');
    }
    _busy = true;
    try {
      final available = obj(await api.request('reminders/push-device/'));
      if (available['available'] != true)
        throw ApiException(
            'Phone alerts are not configured on this server yet.');
      if (!c.mounted ||
          !await confirm(c, 'Enable Echo notifications?',
              'A device registration identifier will be shared with Google Firebase to deliver generic alerts. Private message text, group content, listing details and reminder titles are not sent.'))
        return;
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
            options: const FirebaseOptions(
                apiKey: key,
                appId: appId,
                messagingSenderId: sender,
                projectId: project));
      }
      final fcm = FirebaseMessaging.instance;
      final permission = await fcm.requestPermission();
      if (permission.authorizationStatus != AuthorizationStatus.authorized) {
        throw ApiException(
            'Notification permission was not granted. In-app reminders still work.');
      }
      final token = await fcm.getToken();
      if (token == null)
        throw ApiException('Could not register this phone. Please try again.');
      await api.request('reminders/push-device/',
          method: 'POST', data: {'token': token});
      await _stopListening();
      _api = api;
      _sessionListener = () {
        if (!api.signedIn) {
          unawaited(_stopListening());
        }
      };
      api.addListener(_sessionListener!);
      _refresh = fcm.onTokenRefresh.listen((token) async {
        if (!api.signedIn) return;
        try {
          await api.request('reminders/push-device/',
              method: 'POST', data: {'token': token});
        } catch (_) {/* The user can retry registration from Reminders. */}
      });
      final messenger = c.mounted ? ScaffoldMessenger.of(c) : null;
      _foreground = FirebaseMessaging.onMessage.listen((_) {
        if (api.signedIn && messenger != null && messenger.mounted)
          messenger.showSnackBar(const SnackBar(
              content: Text(
                  'You have a new Echo notification. Open Echo to view it.')));
      });
      if (c.mounted)
        notice(c, 'This phone is registered for Echo notifications');
    } finally {
      _busy = false;
    }
  }

  static Future<void> _stopListening() async {
    if (_sessionListener != null) _api?.removeListener(_sessionListener!);
    _sessionListener = null;
    _api = null;
    await _refresh?.cancel();
    await _foreground?.cancel();
    _refresh = null;
    _foreground = null;
  }

  static Future<void> disable(SankofaApi api) async {
    await api.request('reminders/push-device/', method: 'DELETE');
    await _stopListening();
    if (Firebase.apps.isNotEmpty)
      await FirebaseMessaging.instance.deleteToken();
  }
}
