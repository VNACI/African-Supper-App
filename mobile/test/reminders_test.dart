import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/screens/chat.dart';

void main() {
  testWidgets('long press chat saves a private reference without copying text',
      (t) async {
    Json? saved;
    final api = SankofaApi(
        baseUrl: 'https://sankofa.test/api/v1/',
        client: MockClient((r) async {
          if (r.method == 'POST') {
            saved = obj(jsonDecode(r.body));
            return http.Response('{}', 201);
          }
          return http.Response(
              jsonEncode({
                'results': [
                  {
                    'id': 'chat-id',
                    'other_participant': {'display_name': 'Friend'},
                    'last_message': {'body': 'Sensitive original text'}
                  }
                ]
              }),
              200);
        }));
    await t.pumpWidget(MaterialApp(home: Scaffold(body: ChatsPage(api: api))));
    await t.pumpAndSettle();
    await t.longPress(find.text('Friend'));
    await t.pumpAndSettle();
    expect(find.text('Delete chat'), findsOneWidget);
    await t.tap(find.text('Set a reminder'));
    await t.pumpAndSettle();
    expect(find.text('Your reminder'), findsOneWidget);
    await t.ensureVisible(find.text('Save reminder'));
    await t.tap(find.text('Save reminder'));
    await t.pumpAndSettle();
    expect(saved?['target_type'], 'chat');
    expect(saved?['target_id'], 'chat-id');
    expect(saved?['title'], 'Follow up');
    expect(saved.toString(), isNot(contains('Sensitive original text')));
    await t.pumpWidget(const SizedBox());
    api.dispose();
  });

  testWidgets('chat deletion waits for confirmation and refreshes the list',
      (t) async {
    var deleted = false;
    final api = SankofaApi(
      baseUrl: 'https://sankofa.test/api/v1/',
      client: MockClient((request) async {
        if (request.method == 'DELETE') {
          expect(request.url.path, '/api/v1/messaging/conversations/chat-id/');
          deleted = true;
          return http.Response('', 204);
        }
        return http.Response(
            jsonEncode(deleted
                ? []
                : [
                    {
                      'id': 'chat-id',
                      'other_participant': {
                        'user_id': 'peer',
                        'display_name': 'Friend'
                      }
                    },
                  ]),
            200);
      }),
    );
    await t.pumpWidget(MaterialApp(home: Scaffold(body: ChatsPage(api: api))));
    await t.pumpAndSettle();
    await t.longPress(find.text('Friend'));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete chat'));
    await t.pumpAndSettle();
    expect(deleted, isFalse);
    await t.tap(find.text('Confirm'));
    await t.pumpAndSettle();
    expect(deleted, isTrue);
    expect(find.text('Friend'), findsNothing);
    await t.pumpWidget(const SizedBox());
    api.dispose();
  });
}
