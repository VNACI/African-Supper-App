import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phone_numbers_parser/phone_numbers_parser.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/screens/auth.dart';
import 'package:sankofa_connect/screens/chat.dart';
import 'package:sankofa_connect/screens/groups.dart';
import 'package:sankofa_connect/screens/phone_contacts.dart';

const token = 'a78eddd0-963d-4509-9e1f-408c6b5cddf6';

void main() {
  test(
      'group invitation URLs keep the token in the fragment and reject other websites',
      () {
    final api = SankofaApi(baseUrl: 'https://sankofa.test/api/v1/');
    final uri = Uri.parse(groupInviteUrl(api, token));
    expect(uri.path, '/groups/join/');
    expect(uri.fragment, token);
    expect(uri.query, isEmpty);
    expect(groupInviteToken(uri, api), token);
    expect(groupInviteToken(Uri.parse('sankofa://group/$token'), api), token);
    expect(groupInviteToken(uri.replace(host: 'other.test'), api), isNull);
    api.dispose();
  });

  test('saved phone numbers are normalized locally with a country code', () {
    expect(exactPhone('076 123456', IsoCode.SL), '+23276123456');
    expect(exactPhone('00232 76 123456', IsoCode.NG), '+23276123456');
    expect(exactPhone('0803 123 4567', IsoCode.NG), '+2348031234567');
    expect(exactPhone('76-ABC', IsoCode.SL), isNull);
  });

  testWidgets(
      'new-account contact discovery is optional and phone visibility starts off',
      (tester) async {
    var privacyChanges = 0;
    final api = SankofaApi(
      baseUrl: 'https://sankofa.test/api/v1/',
      client: MockClient((request) async {
        if (request.url.path.endsWith('/profiles/me/privacy/')) {
          if (request.method == 'PATCH') {
            privacyChanges++;
            expect(
                obj(jsonDecode(request.body))['discoverable_by_phone'], isTrue);
          }
          return http.Response('{"discoverable_by_phone":false}', 200);
        }
        return http.Response(
            '{"username":"echo_user","display_name":"Echo User"}', 200);
      }),
    );
    await tester.pumpWidget(MaterialApp(home: ProfileSetupPage(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save and continue'));
    await tester.pumpAndSettle();

    expect(find.text('Find people on Echo'), findsOneWidget);
    expect(find.textContaining('address book and contact names are not stored'),
        findsOneWidget);
    expect(find.byType(SwitchListTile), findsOneWidget);
    expect(privacyChanges, 0);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(privacyChanges, 1);
    await tester.pumpWidget(const SizedBox());
    api.dispose();
  });

  testWidgets('joining a group opens a chat with the voice message control',
      (tester) async {
    var joins = 0;
    final api = SankofaApi(
      baseUrl: 'https://sankofa.test/api/v1/',
      client: MockClient((request) async {
        if (request.url.path.endsWith('/groups/join-link/')) {
          expect(request.method, 'POST');
          expect(obj(jsonDecode(request.body))['token'], token);
          joins++;
          return http.Response('{"id":"group","name":"Group voice"}', 200);
        }
        return http.Response('{"results":[],"next":null}', 200);
      }),
    );
    await tester
        .pumpWidget(MaterialApp(home: JoinGroupPage(api: api, token: token)));
    expect(joins, 0);
    await tester.tap(find.text('Join group'));
    await tester.pumpAndSettle();
    expect(joins, 1);
    expect(find.byType(ChatPage), findsOneWidget);
    expect(find.byTooltip('Record voice message'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    api.dispose();
  });

  testWidgets('group details expose the compact workspace sections',
      (tester) async {
    final api = SankofaApi(
      baseUrl: 'https://sankofa.test/api/v1/',
      client: MockClient((request) async {
        if (request.url.path.endsWith('/groups/group/members/')) {
          return http.Response('{"results":[],"next":null}', 200);
        }
        return http.Response('{}', 200);
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: GroupDetails(
          api: api,
          group: const {
            'id': 'group',
            'name': 'Community workspace',
            'group_type': 'general',
            'owner': 'owner',
            'role': 'owner',
            'description': 'A shared community',
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in [
      'Chat',
      'Noticeboard',
      'Tasks',
      'Polls',
      'Events',
      'Library',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
    api.dispose();
  });
}
