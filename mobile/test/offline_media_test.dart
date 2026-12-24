import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/session_store.dart';
import 'package:sankofa_connect/storage/local_files_native.dart';

void main() {
  test('saved identity is available before the server responds on restart',
      () async {
    const base = 'https://sankofa.test/api/v1/';
    final store = MemorySessionStore();
    final first = SankofaApi(
        baseUrl: base,
        sessionStore: store,
        enableOffline: true,
        client: MockClient((_) async => http.Response(
            '{"access":"a1","refresh":"r1","user":{"id":"account","capabilities":{}}}',
            200)));
    await first.authenticate('auth/email/login/', {'password': 'example'});
    first.dispose();

    final gateway = Completer<http.Response>();
    final reopened = SankofaApi(
        baseUrl: base,
        sessionStore: store,
        enableOffline: true,
        client: MockClient((_) => gateway.future));
    final offline = Completer<void>();
    reopened.addListener(() {
      if (reopened.canOpenOffline && !reopened.signedIn && !offline.isCompleted)
        offline.complete();
    });
    final restore = reopened.restoreSession();
    await offline.future;
    expect(reopened.userId, 'account');
    expect(reopened.signedIn, false);
    expect(jsonDecode(store.values['sankofa.session.v1.$base.offline']!)['id'],
        'account');

    gateway.complete(http.Response(
        '{"access":"a2","refresh":"r2","user":{"id":"account","capabilities":{}}}',
        200));
    await restore;
    expect(reopened.signedIn, true);
    await reopened.clear();
    expect(reopened.canOpenOffline, false);
    expect(store.values, isEmpty);
    reopened.dispose();
  });

  test('private media survives reopening and is isolated to a saved account',
      () async {
    final path = await Directory.systemTemp.createTemp('sankofa-cache-test-');
    addTearDown(() => path.delete(recursive: true));
    final data = Uint8List.fromList([7, 20, 39]);
    final first = LocalFiles('account 1', supportDirectory: () async => path);
    await first.write('media', 'voice', data);
    await first.write('history', 'chat', data);
    final reopened =
        LocalFiles('account 1', supportDirectory: () async => path);
    final other = LocalFiles('account 2', supportDirectory: () async => path);
    expect(await reopened.read('media', 'voice'), data);
    expect(await other.read('media', 'voice'), isNull);
    await reopened.clearMedia();
    expect(await first.read('media', 'voice'), isNull);
    expect(await reopened.read('history', 'chat'), data);

    await reopened.purge();
    await reopened.write('media', 'voice', data);
    expect(await first.read('history', 'chat'), isNull);
    expect(await first.read('media', 'voice'), isNull);
  });
}
