import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sankofa_connect/experience.dart';
import 'package:sankofa_connect/language.dart';
import 'package:sankofa_connect/screens/message_translation.dart';
import 'package:sankofa_connect/session_store.dart';

void main() {
  testWidgets('phone French locale and an English override localize labels',
      (tester) async {
    tester.binding.platformDispatcher.localesTestValue = const [
      Locale('fr', 'FR')
    ];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    final store = MemorySessionStore();
    final experience = EchoExperience(store);
    addTearDown(experience.dispose);
    await tester.pumpWidget(ListenableBuilder(
      listenable: experience,
      builder: (_, __) => MaterialApp(
        locale: experience.locale,
        supportedLocales: const [Locale('en'), Locale('fr')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const Scaffold(body: EchoLabel('Chats')),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Discussions'), findsOneWidget);
    experience.chooseLanguage('en');
    await tester.pumpAndSettle();
    final restored = EchoExperience(store);
    addTearDown(restored.dispose);
    await restored.load();
    expect(restored.locale, const Locale('en'));
    expect(find.text('Chats'), findsOneWidget);
    experience.chooseLanguage('system');
    await tester.pumpAndSettle();
    expect(find.text('Discussions'), findsOneWidget);
  });

  testWidgets(
      'translation sends the chosen direction only to the native bridge',
      (tester) async {
    const channel = MethodChannel('google_mlkit_on_device_translator');
    final bridge = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    bridge.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'nlp#startLanguageTranslator') {
        return call.arguments['target'] == 'fr' ? 'Bonjour' : 'Hello';
      }
      if (call.method == 'nlp#manageLanguageModelModels') return true;
      return null;
    });
    addTearDown(() => bridge.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: Builder(
              builder: (context) => TextButton(
                    onPressed: () =>
                        showMessageTranslation(context, 'Hello there'),
                    child: const Text('Open translation'),
                  ))),
    ));
    await tester.tap(find.text('Open translation'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.text('Choose translation direction'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English to French'));
    await tester.pumpAndSettle();
    expect(find.text('Bonjour'), findsOneWidget);
    expect(find.text('Hello there'), findsOneWidget);
    expect(
        calls
            .firstWhere((c) => c.method == 'nlp#startLanguageTranslator')
            .arguments,
        containsPair('source', 'en'));
    await tester.tap(find.text('French to English'));
    await tester.pumpAndSettle();
    expect(find.text('Hello'), findsOneWidget);
    expect(
        calls
            .where((c) => c.method == 'nlp#startLanguageTranslator')
            .last
            .arguments,
        containsPair('target', 'en'));
  });
}
