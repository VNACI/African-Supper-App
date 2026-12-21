import 'package:flutter/material.dart';

import 'session_store.dart';

/// Device-only appearance and introduction settings. No user data is stored here.
class EchoExperience extends ChangeNotifier {
  EchoExperience(this.store);
  final SessionStore store;
  static const _key = 'echo.appearance.v1';
  static const _dataKey = 'echo.data-saver.v1';
  static const _autoplayKey = 'echo.autoplay.v1';
  static const _languageKey = "echo.language.v1";
  static const _introKey = 'echo.introduction.v1';
  static const _displayScaleKey = 'echo.display-scale.v1';
  static const _chatScaleKey = 'echo.chat-scale.v1';
  static const _contactScaleKey = 'echo.contact-scale.v1';

  ThemeMode theme = ThemeMode.system;
  String language = 'system';
  double displayScale = 1, chatTextScale = 1, contactNameScale = 1;
  Locale? get locale => language == 'system' ? null : Locale(language);
  bool introduced = true, dataSaver = false, autoplay = true;
  bool _disposed = false;
  Future<void> _writes = Future.value();

  Future<void> load() async {
    try {
      final values = await Future.wait([
        store.read(_key),
        store.read(_introKey),
        store.read(_dataKey),
        store.read(_autoplayKey),
        store.read(_languageKey),
        store.read(_displayScaleKey),
        store.read(_chatScaleKey),
        store.read(_contactScaleKey),
      ]);
      if (_disposed) return;
      theme = ThemeMode.values.byName(values.first ?? ThemeMode.system.name);
      introduced = values[1] == 'done';
      dataSaver = values[2] == 'on';
      autoplay = values[3] != 'off';
      language = const ["en", "fr"].contains(values[4]) ? values[4]! : "system";
      displayScale = _readScale(values[5]);
      chatTextScale = _readScale(values[6]);
      contactNameScale = _readScale(values[7]);
      notifyListeners();
    } catch (_) {
      // The app can open even when device storage is unavailable.
    }
  }

  double _readScale(String? value) =>
      (double.tryParse(value ?? '') ?? 1).clamp(0.85, 1.5).toDouble();

  void chooseDisplayScale(double value) =>
      _chooseScale(_displayScaleKey, value, (scale) => displayScale = scale);

  void chooseChatTextScale(double value) =>
      _chooseScale(_chatScaleKey, value, (scale) => chatTextScale = scale);

  void chooseContactNameScale(double value) => _chooseScale(
      _contactScaleKey, value, (scale) => contactNameScale = scale);

  void _chooseScale(String key, double value, void Function(double) update) {
    final scale = value.clamp(0.85, 1.5).toDouble();
    if ((scale - _currentScale(key)).abs() < 0.001) return;
    update(scale);
    _save(key, scale.toStringAsFixed(2));
  }

  double _currentScale(String key) => switch (key) {
        _displayScaleKey => displayScale,
        _chatScaleKey => chatTextScale,
        _ => contactNameScale,
      };

  void chooseLanguage(String value) {
    if (!const ['system', 'en', 'fr'].contains(value) || value == language)
      return;
    language = value;
    _save(_languageKey, value);
  }

  void chooseTheme(ThemeMode value) {
    if (theme == value) return;
    theme = value;
    _save(_key, value.name);
  }

  void chooseDataSaver(bool value) {
    if (dataSaver == value) return;
    dataSaver = value;
    _save(_dataKey, value ? 'on' : 'off');
  }

  void chooseAutoplay(bool value) {
    if (autoplay == value) return;
    autoplay = value;
    _save(_autoplayKey, value ? 'on' : 'off');
  }

  void finishIntroduction() {
    if (introduced) return;
    introduced = true;
    _save(_introKey, 'done');
  }

  void _save(String key, String value) {
    notifyListeners();
    _writes = _writes.then((_) async {
      try {
        await store.write(key, value);
      } catch (_) {
        // Apply the choice for the current session.
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class EchoExperienceScope extends InheritedNotifier<EchoExperience> {
  const EchoExperienceScope({
    super.key,
    required EchoExperience experience,
    required super.child,
  }) : super(notifier: experience);

  static EchoExperience? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<EchoExperienceScope>()
      ?.notifier;
}

class EchoTextScaler extends TextScaler {
  const EchoTextScaler(this.systemScaler, this.preferenceScale);

  final TextScaler systemScaler;
  final double preferenceScale;

  // Flutter 3.24.5 still requires this legacy getter on TextScaler.
  // Keep it as a concrete member without @override: newer SDK analyzer
  // metadata does not expose it as an overridable member.
  double get textScaleFactor => systemScaler.textScaleFactor * preferenceScale;

  @override
  double scale(double fontSize) =>
      systemScaler.scale(fontSize * preferenceScale);

  @override
  int compareTo(TextScaler other) => scale(14).compareTo(other.scale(14));
}
