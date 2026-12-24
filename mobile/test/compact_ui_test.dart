import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/main.dart';
import 'package:sankofa_connect/screens/account.dart';
import 'package:sankofa_connect/screens/chat.dart';
import 'package:sankofa_connect/screens/community.dart';
import 'package:sankofa_connect/screens/family.dart';
import 'package:sankofa_connect/screens/people.dart';
import 'package:sankofa_connect/screens/wallet.dart';
import 'package:sankofa_connect/ui.dart';

void main() {
  for (final width in [320.0, 360.0, 390.0, 430.0]) {
    for (final scale in [1.0, 1.8]) {
      testWidgets(
          'five Echo actions share one row at ${width.toInt()} px and $scale scale',
          (tester) async {
        tester.view.physicalSize = Size(width, 740);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final api = SankofaApi(baseUrl: 'https://echo.test/api/v1/')
          ..me = {'id': 'viewer'};
        await tester.pumpWidget(MaterialApp(
          theme: scale == 1.0 ? AppTheme.light : AppTheme.dark,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
              body: SingleChildScrollView(
                  child: PostCard(
            api: api,
            post: const {
              'id': 'echo',
              'author': 'another-user',
              'body': 'A compact Echo',
              'audience': 'public',
              'saved_by_me': false,
              'reposted_by_me': false,
              'creator': {
                'display_name': 'Aminata',
                'username': 'aminata_demo'
              },
              'created_at': '2026-11-26T01:00:00Z',
            },
            reload: () {},
          ))),
        ));
        await tester.pumpAndSettle();
        final actions = ['Like', 'Comment', 'ReEcho', 'Share', 'Save']
            .map((name) => tester.getRect(find.byTooltip(name)))
            .toList();
        expect(actions.map((r) => r.top).toSet(), hasLength(1));
        expect(actions.map((r) => r.bottom).toSet(), hasLength(1));
        expect(actions.every((r) => r.width >= 48 && r.height >= 48), isTrue);
        for (var i = 1; i < actions.length; i++) {
          expect(actions[i].left, closeTo(actions[i - 1].right, .01));
        }
        if (width == 430 && scale == 1.0) {
          expect(find.text('Comment'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        api.dispose();
      });
    }
  }

  testWidgets('private Echo does not offer redistribution or external sharing',
      (tester) async {
    final api = SankofaApi(baseUrl: 'https://echo.test/api/v1/')
      ..me = {'id': 'viewer'};
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PostCard(
      api: api,
      post: const {
        'id': 'echo',
        'author': 'another-user',
        'body': 'Private Echo',
        'audience': 'private',
        'saved_by_me': false,
        'creator': {'display_name': 'Aminata'}
      },
      reload: () {},
    ))));
    expect(find.byTooltip('ReEcho'), findsNothing);
    expect(find.byTooltip('Share'), findsNothing);
    expect(find.byTooltip('Save'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });

  testWidgets(
      'Community tabs remain readable and reachable in large French text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = SankofaApi(
      baseUrl: 'https://echo.test/api/v1/',
      client: MockClient((_) async => http.Response('{"results":[]}', 200)),
    );
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      locale: const Locale('fr'),
      supportedLocales: const [Locale('en'), Locale('fr')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(1.8)),
        child: child!,
      ),
      home: Scaffold(body: CommunityPage(api: api)),
    ));
    await tester.pumpAndSettle();
    final following =
        tester.renderObject<RenderParagraph>(find.text('Abonnements'));
    expect(following.didExceedMaxLines, isFalse);
    final tabs = find.byType(SingleChildScrollView).first;
    await tester.drag(tabs, const Offset(-480, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Statuts'));
    await tester.pumpAndSettle();
    expect(find.text('Ajouter au statut'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });

  testWidgets('Chats searches the loaded list and opens the existing New chat',
      (tester) async {
    final api = SankofaApi(
      baseUrl: 'https://echo.test/api/v1/',
      client: MockClient((request) async => http.Response(
          request.url.path.endsWith('/conversations/')
              ? '{"results":[{"id":"first","unread_count":1,"other_participant":{"display_name":"Aminata"}},{"id":"second","unread_count":0,"other_participant":{"display_name":"Mohamed"}}]}'
              : '{"results":[]}',
          200)),
    );
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: ChatsPage(api: api)),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Mohamed');
    await tester.pumpAndSettle();
    expect(find.text('Aminata'), findsNothing);
    expect(find.text('Mohamed'), findsNWidgets(2));
    await tester.tap(find.byTooltip('Clear search'));
    await tester.tap(find.text('Unread'));
    await tester.pumpAndSettle();
    expect(find.text('Aminata'), findsOneWidget);
    expect(find.text('Mohamed'), findsNothing);
    await tester.tap(find.text('New chat'));
    await tester.pumpAndSettle();
    expect(find.byType(PeoplePage), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });

  testWidgets(
      'You puts Family Link and Wallet first and keeps one download route',
      (tester) async {
    const device = MethodChannel('echo/device');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        device, (_) async => <String, dynamic>{});
    addTearDown(() => messenger.setMockMethodCallHandler(device, null));
    final api = SankofaApi(
      baseUrl: 'https://echo.test/api/v1/',
      client: MockClient((request) async => http.Response(
          request.url.path.endsWith('/profiles/me/')
              ? '{"display_name":"Aminata","username":"aminata"}'
              : '{"results":[]}',
          200)),
    )..me = {'id': 'viewer'};
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: AccountPage(api: api)),
    ));
    await tester.pumpAndSettle();
    final family = find.text('Family Link');
    final wallet = find.text('Wallet');
    final security = find.text('Account and security');
    expect(
        tester.getTopLeft(family).dy, lessThan(tester.getTopLeft(wallet).dy));
    expect(
        tester.getTopLeft(wallet).dy, lessThan(tester.getTopLeft(security).dy));
    expect(find.text('Downloads'), findsNothing);
    await tester.tap(family);
    await tester.pumpAndSettle();
    expect(find.byType(FamilyPage), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(wallet);
    await tester.pumpAndSettle();
    expect(find.byType(WalletPage), findsOneWidget);
    expect(find.text('Send money'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    final downloads = find.text('Chat downloads');
    await tester.scrollUntilVisible(downloads, 180);
    expect(downloads, findsOneWidget);
    final downloadRow =
        find.ancestor(of: downloads, matching: find.byType(ListTile));
    await Scrollable.ensureVisible(tester.element(downloadRow), alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(downloadRow);
    await tester.pumpAndSettle();
    expect(find.byType(DownloadedAttachmentsPage), findsOneWidget);
    expect(find.text('No downloads yet'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });

  testWidgets('compact navigation and composer fit a narrow keyboard layout',
      (tester) async {
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = SankofaApi(
      baseUrl: 'https://echo.test/api/v1/',
      client: MockClient((request) async => http.Response(
            request.url.path.endsWith('/profiles/me/')
                ? '{"display_name":"Aminata","username":"aminata_demo","bio":"Based in Salone."}'
                : '{"results":[]}',
            200,
          )),
    )..me = {
        'id': 'viewer',
        'features': {'echo_search_and_saves': true}
      };

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!),
      home: Builder(
          builder: (context) => Scaffold(
                  body: Column(children: [
                TextButton(
                    onPressed: () => go(context,
                        ChatPage(api: api, id: 'chat', title: 'Aminata')),
                    child: const Text('Open chat')),
                Expanded(child: HomePage(api: api)),
              ]))),
    ));
    await tester.pumpAndSettle();
    for (final tab in [1, 3, 4]) {
      await tester.tap(find.byType(NavigationDestination).at(tab));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    // Keeping the active account while navigating preserves the text draft.
    await tester.tap(find.text('Open chat'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetViewInsets);
    await tester.enterText(find.byType(TextField), 'A draft\nwith two lines');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Send message'), findsOneWidget);
    expect(find.byTooltip('Attachments and emoji'), findsOneWidget);
    expect(tester.takeException(), isNull);
    tester.view.resetViewInsets();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open chat'));
    await tester.pumpAndSettle();
    expect(find.text('A draft\nwith two lines'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });
}
