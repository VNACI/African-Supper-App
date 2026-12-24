import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/community/composer.dart';
import 'package:sankofa_connect/ui.dart';

void main() {
  testWidgets('post composer defaults private and preserves backend contract',
      (t) async {
    Json? saved;
    final api = SankofaApi(
        baseUrl: 'https://sankofa.test/api/v1/',
        client: MockClient((r) async {
          saved = obj(jsonDecode(r.body));
          return http.Response('{}', 201);
        }));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (c) => TextButton(
                    onPressed: () => composeCommunity(c, api, story: false),
                    child: const Text('Compose'))))));
    await t.tap(find.text('Compose'));
    await t.pumpAndSettle();
    expect(find.text('Only me'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'Hello community');
    await t.ensureVisible(find.widgetWithText(FilledButton, 'Echo'));
    await t.tap(find.widgetWithText(FilledButton, 'Echo'));
    await t.pumpAndSettle();
    expect(saved?['body'], 'Hello community');
    expect(saved?['audience'], 'private');
    expect(saved?['publish_key'], isNotEmpty);
    expect(saved?['media_ids'], isEmpty);
    api.dispose();
  });
  testWidgets('pagination appends data and retries errors', (t) async {
    var attempts = 0;
    final api = SankofaApi(
        baseUrl: 'https://sankofa.test/api/v1/',
        client: MockClient((r) async {
          attempts++;
          if (attempts <= 2)
            return http.Response('{"detail":"Try later"}', 503);
          if (r.url.queryParameters['page'] == '2')
            return http.Response(
                '{"results":[{"id":"2","name":"Second"}],"next":null}', 200);
          return http.Response(
              '{"results":[{"id":"1","name":"First"}],"next":"https://sankofa.test/api/v1/groups/?page=2"}',
              200);
        }));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PageList(
                api: api, path: 'groups/', tile: (p, _) => Text(p['name'])))));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(attempts, 2);
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(find.text('First'), findsOneWidget);
    await t.tap(find.text('Load more'));
    await t.pumpAndSettle();
    expect(find.text('First'), findsOneWidget);
    expect(find.text('Second'), findsOneWidget);
    api.dispose();
  });
  for (final oldestFirst in [false, true]) {
    testWidgets(
        'refresh preserves long history and catches new messages ($oldestFirst)',
        (t) async {
      var updated = false;
      final key = GlobalKey<PageListState>();
      final api = SankofaApi(
          baseUrl: 'https://sankofa.test/api/v1/',
          client: MockClient((r) async {
            final newest = updated ? 61 : 60;
            final page = int.parse(r.url.queryParameters['page'] ?? '1');
            var data = List.generate(
                newest,
                (i) => {
                      'id': '${newest - i}',
                      'name': 'Message ${newest - i}'
                    }).skip((page - 1) * 50).take(50).toList();
            if (oldestFirst) data = data.reversed.toList();
            return http.Response(
                jsonEncode({
                  'results': data,
                  'next': page == 1 ? 'messages/?page=2' : null
                }),
                200);
          }));
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: PageList(
                  key: key,
                  api: api,
                  path: 'messages/',
                  olderFirst: oldestFirst,
                  tile: (m, _) => Text(m['name'])))));
      await t.pumpAndSettle();
      await key.currentState!.more();
      await t.pumpAndSettle();
      expect(key.currentState!.items.length, 60);
      updated = true;
      await key.currentState!.reload(preserveHistory: true);
      await t.pumpAndSettle();
      expect(key.currentState!.items.length, 61);
      expect(key.currentState!.items.map((m) => m['id']).toSet().length, 61);
      expect(key.currentState!.items.any((m) => m['id'] == '1'), true);
      expect(key.currentState!.items.any((m) => m['id'] == '61'), true);
      await t.pumpWidget(const SizedBox.shrink());
      api.dispose();
    });
  }
}
