import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/community/composer.dart';
import 'package:sankofa_connect/experience.dart';
import 'package:sankofa_connect/main.dart';
import 'package:sankofa_connect/screens/chat.dart';
import 'package:sankofa_connect/screens/market.dart';
import 'package:sankofa_connect/screens/welcome.dart';
import 'package:sankofa_connect/session_store.dart';
import 'package:sankofa_connect/ui.dart';

class _PreviewFileSelector extends FileSelectorPlatform {
  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async =>
      XFile.fromData(Uint8List.fromList(utf8.encode('Meeting notes')),
          path: 'notes.txt', name: 'notes.txt', mimeType: 'text/plain');
}

void main() {
  test('light and dark themes keep form borders and text legible', () {
    double contrast(Color a, Color b) {
      final first = a.computeLuminance();
      final second = b.computeLuminance();
      return (math.max(first, second) + 0.05) /
          (math.min(first, second) + 0.05);
    }

    expect(AppTheme.light.colorScheme.primary, const Color(0xffE0652D));
    expect(AppTheme.light.colorScheme.secondary, const Color(0xff1E7A5F));
    expect(AppTheme.light.colorScheme.tertiary, const Color(0xffE8B33D));

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final scheme = theme.colorScheme;
      final fields = theme.inputDecorationTheme;
      expect(
          contrast(fields.enabledBorder!.borderSide.color, fields.fillColor!),
          greaterThanOrEqualTo(3));
      expect(contrast(scheme.onSurface, scheme.surface),
          greaterThanOrEqualTo(4.5));
      expect(contrast(scheme.onPrimary, scheme.primary),
          greaterThanOrEqualTo(4.5));
    }
  });

  test('marketplace image MIME detection trusts file signatures', () {
    final pngBytes = Uint8List.fromList([
      0x89,
      0x50,
      0x4e,
      0x47,
      0x0d,
      0x0a,
      0x1a,
      0x0a,
      0x00,
      0x00,
      0x00,
      0x0d,
      0x49,
      0x48,
      0x44,
      0x52,
    ]);
    final mislabeled = XFile.fromData(
      pngBytes,
      path: 'photo.jpg',
      name: 'photo.jpg',
      mimeType: 'image/jpeg',
    );
    expect(marketplaceImageMimeType(mislabeled, pngBytes), 'image/png');

    final documentBytes = Uint8List.fromList([0x25, 0x50, 0x44, 0x46]);
    final document = XFile.fromData(
      documentBytes,
      path: 'notes.pdf',
      name: 'notes.pdf',
      mimeType: 'application/pdf',
    );
    expect(
      () => marketplaceImageMimeType(document, documentBytes),
      throwsA(isA<ApiException>()),
    );
  });

  testWidgets('back from Community returns to the loaded Chats tab',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var conversationLoads = 0;
    final api = SankofaApi(
      baseUrl: 'https://echo.test/api/v1/',
      client: MockClient((request) async {
        if (request.url.path.endsWith('/conversations/')) {
          conversationLoads++;
          return http.Response(
              '{"results":[{"id":"chat","other_participant":{"display_name":"Kadi"}}]}',
              200);
        }
        return http.Response('{"results":[]}', 200);
      }),
    );
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: HomePage(api: api),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Kadi'), findsOneWidget);
    await tester.tap(find.byType(NavigationDestination).at(1));
    await tester.pumpAndSettle();
    expect(find.text('Kadi'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Kadi'), findsOneWidget);
    expect(conversationLoads, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });

  testWidgets('failed chat upload retains the file and retries the same send',
      (tester) async {
    final selector = FileSelectorPlatform.instance;
    FileSelectorPlatform.instance = _PreviewFileSelector();
    addTearDown(() => FileSelectorPlatform.instance = selector);

    final attempts = <String>[];
    final api = SankofaApi(
      baseUrl: 'https://echo.test/api/v1/',
      client: MockClient((request) async {
        if (!request.url.path.endsWith('/attachment/')) {
          return http.Response('{"results":[]}', 200);
        }
        expect(request.body, contains('Meeting notes'));
        expect(request.body, contains('A message with a file'));
        attempts.add(RegExp(r'name="client_id"\r\n\r\n([^\r]+)')
            .firstMatch(request.body)![1]!);
        if (attempts.length == 1) throw http.ClientException('Offline');
        return http.Response('{"id":"sent-message"}', 201);
      }),
    )..me = {
        'features': {'direct_send_replay': true}
      };

    await tester.pumpWidget(MaterialApp(
      home: ChatPage(api: api, id: 'chat', title: 'My conversation'),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'A message with a file');
    await tester.tap(find.byTooltip('Attach a file'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Document · 20 MB'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Send file'));
    await tester.pumpAndSettle();
    expect(find.text('notes.txt'), findsOneWidget);
    expect(find.text('Upload interrupted. Retry when your connection returns.'),
        findsOneWidget);
    await tester.tap(find.byTooltip('Retry attachment'));
    await tester.pumpAndSettle();
    expect(attempts, hasLength(2));
    expect(attempts[1], attempts[0]);
    expect(find.byTooltip('Retry attachment'), findsNothing);
    expect(find.text('A message with a file'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });

  testWidgets('notification read survives a category request in flight',
      (tester) async {
    final response = Completer<http.Response>();
    final api = SankofaApi(
      baseUrl: 'https://echo.test/api/v1/',
      client: MockClient((_) => response.future),
    );
    final list = GlobalKey<PageListState>();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PageList(
          key: list,
          api: api,
          path: 'notifications/?category=reechoes',
          tile: (row, _) => Text(row['read_at'] == null ? 'Unread' : 'Read'),
        ),
      ),
    ));
    list.currentState!.notificationRead('echo', '2026-11-26T00:00:00Z');
    response.complete(http.Response('{"results":[{"id":"echo"}]}', 200));
    await tester.pumpAndSettle();
    expect(find.text('Read'), findsOneWidget);
    expect(find.byType(EchoLoadingRows), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });

  testWidgets('editing an existing Echo protects unsaved writing',
      (tester) async {
    final api = SankofaApi(baseUrl: 'https://echo.test/api/v1/');
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: Builder(builder: (context) {
        return Scaffold(
          body: TextButton(
            onPressed: () => go(
              context,
              CommunityComposer(
                api: api,
                story: false,
                item: const {'id': 'echo', 'body': 'Original Echo'},
              ),
            ),
            child: const Text('Open composer'),
          ),
        );
      }),
    ));
    await tester.tap(find.text('Open composer'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'New writing');
    await tester.pump();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Unsaved changes'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('New writing'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard changes'));
    await tester.pumpAndSettle();
    expect(find.text('Open composer'), findsOneWidget);
    api.dispose();
  });

  testWidgets('introduction is skippable on a small display at large text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var finished = false;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: MediaQuery(
        data: const MediaQueryData(
            textScaler: TextScaler.linear(1.6), disableAnimations: true),
        child: EchoIntroduction(finish: () => finished = true),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Find your people'), findsOneWidget);
    await tester.tap(find.text('Skip'));
    expect(finished, isTrue);
    expect(tester.takeException(), isNull);
  });

  test('appearance and completed introduction persist on the device', () async {
    final store = MemorySessionStore();
    final initial = EchoExperience(store);
    await initial.load();
    expect(initial.introduced, isFalse);
    initial.chooseTheme(ThemeMode.dark);
    initial.chooseDataSaver(true);
    initial.chooseAutoplay(false);
    initial.chooseDisplayScale(1.2);
    initial.chooseChatTextScale(1.3);
    initial.chooseContactNameScale(1.4);
    initial.finishIntroduction();
    await Future<void>.delayed(Duration.zero);
    final reopened = EchoExperience(store);
    await reopened.load();
    expect(reopened.theme, ThemeMode.dark);
    expect(reopened.dataSaver, isTrue);
    expect(reopened.autoplay, isFalse);
    expect(reopened.displayScale, 1.2);
    expect(reopened.chatTextScale, 1.3);
    expect(reopened.contactNameScale, 1.4);
    expect(reopened.introduced, isTrue);
    initial.dispose();
    reopened.dispose();
  });

  testWidgets('long lists construct only rows near the viewport',
      (tester) async {
    final api = SankofaApi(
        baseUrl: 'https://echo.test/api/v1/',
        client: MockClient((_) async {
          return http.Response.bytes(
              utf8.encode(jsonEncode({
                'results': List.generate(100, (index) => {'id': '$index'}),
              })),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }));
    var built = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Frame(
          title: 'List test',
          child: PageList(
            api: api,
            path: 'test/',
            tile: (row, _) {
              built++;
              return SizedBox(height: 72, child: Text('Row ${row['id']}'));
            },
          )),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Row 0'), findsOneWidget);
    expect(built, inInclusiveRange(1, 24));
    // The baseline built all 100 row widgets before passing them to ListView.
    debugPrint(
        'Echo list performance fixture: $built of 100 initial rows built.');
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });
}
