import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/main.dart';
import 'package:sankofa_connect/session_store.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

const server = 'https://sankofa.test/api/v1/';
const key = 'sankofa.session.v1.$server';
http.Response ok(String body) => http.Response(body, 200);
MemorySessionStore saved() => MemorySessionStore()
  ..values[key] = jsonEncode({'refresh': 'r1', 'device_id': 'device-one'});

void main() {
  for (final signup in [false, true]) {
    testWidgets(
        'a slow first account response completes without replay (signup=$signup)',
        (tester) async {
      var submissions = 0;
      final reply = Completer<http.Response>();
      final api = SankofaApi(
        baseUrl: server,
        client: MockClient((request) async {
          submissions++;
          return reply.future;
        }),
      );
      final submitted = api.authenticate(
        signup ? 'auth/email/register/' : 'auth/email/login/',
        {if (signup) 'request_id': 'stable-request-id'},
        newAccount: signup,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 75));
      expect(api.signedIn, isFalse);
      reply.complete(ok(
          '{"access":"a","refresh":"r","user":{"id":"user","capabilities":{}}}'));
      await tester.pump();
      await submitted;
      expect(api.signedIn, isTrue);
      expect(submissions, 1);
      api.dispose();
    });
  }

  test('signup survives a new client and saves rotated credentials only',
      () async {
    final store = MemorySessionStore();
    final first = SankofaApi(
        baseUrl: server,
        sessionStore: store,
        client: MockClient((r) async => r.url.path.endsWith('/me/')
            ? ok('{"id":"user","email":"private@example.test"}')
            : ok('{"access":"a1","refresh":"r1"}')));
    await first
        .authenticate('auth/email/register/', {'password': 'private-password'});
    final device = first.deviceId;
    expect(
        jsonDecode(store.values[key]!), {'refresh': 'r1', 'device_id': device});
    first.dispose();
    final second = SankofaApi(
        baseUrl: server,
        sessionStore: store,
        client: MockClient((r) async {
          if (r.url.path.endsWith('/token/refresh/')) {
            expect(jsonDecode(r.body)['refresh'], 'r1');
            expect(jsonDecode(r.body)['request_id'], isNotEmpty);
            return ok('{"access":"a2","refresh":"r2"}');
          }
          expect(r.headers['Authorization'], 'Bearer a2');
          return ok('{"id":"user"}');
        }));
    await second.restoreSession();
    expect(second.signedIn, true);
    expect(second.userId, 'user');
    expect(second.deviceId, device);
    expect(jsonDecode(store.values[key]!)['refresh'], 'r2');
    second.dispose();
  });

  for (final status in [400, 401, 403]) {
    test('invalid or revoked session $status removes saved credentials',
        () async {
      final store = saved();
      final api = SankofaApi(
          baseUrl: server,
          sessionStore: store,
          client: MockClient((r) async => http.Response('{}', status)));
      await api.restoreSession();
      expect(api.signedIn, false);
      expect(store.values, isEmpty);
      api.dispose();
    });
  }

  test(
      'signup retries the same request after a lost reply and skips another profile call',
      () async {
    final store = MemorySessionStore();
    final requests = <Json>[];
    final api = SankofaApi(
        baseUrl: server,
        sessionStore: store,
        client: MockClient((r) async {
          expect(r.url.path, endsWith('/email/register/'));
          requests.add(obj(jsonDecode(r.body)));
          if (requests.length == 1) throw http.ClientException('response lost');
          return ok(
              '{"access":"a1","refresh":"r1","user":{"id":"user","capabilities":{}}}');
        }));
    await api.authenticate(
        'auth/email/register/',
        {
          'email': 'test@example.test',
          'password': 'Sankofa-Strong-6!',
          'request_id': 'same'
        },
        newAccount: true);
    expect(requests.length, 2);
    expect(requests.first, requests.last);
    expect(api.profileSetupPending, true);
    expect(api.signedIn, true);
    expect(store.values[key], isNot(contains('Sankofa-Strong-6!')));
    api.dispose();
  });

  test('startup can retry a protected refresh and sign in from that response',
      () async {
    final store = saved();
    final requests = <Json>[];
    final api = SankofaApi(
        baseUrl: server,
        sessionStore: store,
        client: MockClient((r) async {
          expect(r.url.path, endsWith('/token/refresh/'));
          requests.add(obj(jsonDecode(r.body)));
          if (requests.length == 1) return http.Response('', 503);
          return ok(
              '{"access":"a2","refresh":"r2","user":{"id":"user","capabilities":{}}}');
        }));
    await api.restoreSession();
    expect(requests.length, 2);
    expect(requests.first, requests.last);
    expect(requests.first['include_user'], true);
    expect(api.userId, 'user');
    expect(api.signedIn, true);
    api.dispose();
  });

  test('online requests can run while saving the legacy download scope',
      () async {
    final store = DelayedLegacyStore()
      ..values[key] = saved().values[key]!
      ..values['$key.offline'] = jsonEncode({
        'id': 'user',
        'key': 'legacy-scope',
        'device_id': 'device-one',
      });
    final api = SankofaApi(
        baseUrl: server,
        enableOffline: true,
        sessionStore: store,
        client: MockClient((request) async {
          if (request.url.path.endsWith('/token/refresh/')) {
            return ok(
                '{"access":"a2","refresh":"r2","user":{"id":"user","capabilities":{}}}');
          }
          expect(request.headers['Authorization'], 'Bearer a2');
          return ok('{"results":[]}');
        }));
    final restoring = api.restoreSession();
    try {
      await store.started.future.timeout(const Duration(seconds: 2));
      expect(api.signedIn, isTrue);
      expect(await api.request('messaging/conversations/'), {'results': []});
    } finally {
      store.release.complete();
      await restoring;
      api.dispose();
    }
  });

  test('server failure preserves session and retry restores it', () async {
    final store = saved();
    var offline = true;
    final api = SankofaApi(
        baseUrl: server,
        sessionStore: store,
        client: MockClient((r) async {
          if (offline) return http.Response('{}', 503);
          return r.url.path.endsWith('/token/refresh/')
              ? ok('{"access":"a2","refresh":"r2"}')
              : ok('{"id":"user"}');
        }));
    await expectLater(api.restoreSession(), throwsA(isA<ApiException>()));
    expect(api.signedIn, false);
    expect(jsonDecode(store.values[key]!)['refresh'], 'r1');
    offline = false;
    await api.restoreSession();
    expect(api.signedIn, true);
    api.dispose();
  });

  test('failed profile load keeps newly rotated refresh for retry', () async {
    final store = saved();
    final api = SankofaApi(
        baseUrl: server,
        sessionStore: store,
        client: MockClient((r) async => r.url.path.endsWith('/token/refresh/')
            ? ok('{"access":"a2","refresh":"r2"}')
            : http.Response('{}', 503)));
    await expectLater(api.restoreSession(), throwsA(isA<ApiException>()));
    expect(api.signedIn, false);
    expect(jsonDecode(store.values[key]!)['refresh'], 'r2');
    api.dispose();
  });

  test('offline logout removes saved credentials and next launch is signed out',
      () async {
    final store = saved();
    var offline = false;
    final api = SankofaApi(
        baseUrl: server,
        sessionStore: store,
        client: MockClient((r) async {
          if (offline) throw http.ClientException('offline');
          return r.url.path.endsWith('/token/refresh/')
              ? ok('{"access":"a2","refresh":"r2"}')
              : ok('{"id":"user"}');
        }));
    await api.restoreSession();
    offline = true;
    await expectLater(api.logout(), throwsA(isA<ApiException>()));
    expect(store.values, isEmpty);
    expect(api.signedIn, false);
    api.dispose();
    final reopened = SankofaApi(
        baseUrl: server,
        sessionStore: store,
        client: MockClient(
            (_) async => throw StateError('Must not contact server')));
    await reopened.restoreSession();
    expect(reopened.signedIn, false);
    reopened.dispose();
  });

  test('logout during restoration cannot resurrect saved session', () async {
    final store = saved();
    final started = Completer<void>();
    final response = Completer<http.Response>();
    final api = SankofaApi(
        baseUrl: server,
        sessionStore: store,
        client: MockClient((_) {
          started.complete();
          return response.future;
        }));
    final restoring = api.restoreSession();
    await started.future;
    await api.clear();
    response.complete(ok('{"access":"a2","refresh":"r2"}'));
    await restoring;
    expect(api.signedIn, false);
    expect(store.values, isEmpty);
    api.dispose();
  });

  test('malformed record is removed and different servers are isolated',
      () async {
    final store = saved();
    final other =
        SankofaApi(baseUrl: 'https://other.test/api/v1/', sessionStore: store);
    await other.restoreSession();
    expect(other.signedIn, false);
    expect(store.values.length, 1);
    other.dispose();
    store.values[key] = 'broken-json';
    final api = SankofaApi(baseUrl: server, sessionStore: store);
    await api.restoreSession();
    expect(store.values, isEmpty);
    api.dispose();
  });

  test('lost refresh response reuses the persisted request ID after reopening',
      () async {
    final store = saved();
    String? requestId;
    final first = SankofaApi(
        baseUrl: server,
        sessionStore: store,
        client: MockClient((r) async {
          requestId = jsonDecode(r.body)['request_id'];
          throw http.ClientException('response lost');
        }));
    await expectLater(first.restoreSession(), throwsA(isA<ApiException>()));
    expect(requestId, isNotEmpty);
    expect(jsonDecode(store.values[key]!)['refresh_request_id'], requestId);
    first.dispose();
    final reopened = SankofaApi(
        baseUrl: server,
        sessionStore: store,
        client: MockClient((r) async {
          if (r.url.path.endsWith('/token/refresh/')) {
            expect(jsonDecode(r.body)['request_id'], requestId);
            expect(jsonDecode(r.body)['refresh'], 'r1');
            return ok('{"access":"a2","refresh":"r2"}');
          }
          return ok('{"id":"user"}');
        }));
    await reopened.restoreSession();
    expect(reopened.signedIn, true);
    expect(jsonDecode(store.values[key]!)['refresh_request_id'], isNull);
    reopened.dispose();
  });

  test('logout queues deletion after a pending credential write', () async {
    final store = DelayedStore();
    final api = SankofaApi(
        baseUrl: server,
        sessionStore: store,
        client: MockClient((r) async => ok('{"access":"a1","refresh":"r1"}')));
    final signingIn = api.authenticate('auth/email/login/', {});
    final assertion = expectLater(signingIn, throwsA(isA<ApiException>()));
    await store.started.future;
    final clearing = api.clear();
    store.release.complete();
    await clearing;
    await assertion;
    expect(store.values, isEmpty);
    expect(api.signedIn, false);
    api.dispose();
  });

  test('concurrent expired requests rotate once and persist the current token',
      () async {
    final store = MemorySessionStore();
    var rotations = 0;
    final ready = Completer<void>();
    final rotated = Completer<http.Response>();
    final api = SankofaApi(
        baseUrl: server,
        sessionStore: store,
        client: MockClient((r) async {
          if (r.url.path.endsWith('/login/'))
            return ok('{"access":"a1","refresh":"r1"}');
          if (r.url.path.endsWith('/me/')) return ok('{"id":"user"}');
          if (r.url.path.endsWith('/token/refresh/')) {
            rotations++;
            ready.complete();
            return rotated.future;
          }
          return r.headers['Authorization'] == 'Bearer a1'
              ? http.Response('{}', 401)
              : ok('[]');
        }));
    await api.authenticate('auth/email/login/', {});
    final one = api.request('contacts/');
    final two = api.request('groups/');
    await ready.future;
    rotated.complete(ok('{"access":"a2","refresh":"r2"}'));
    await Future.wait([one, two]);
    expect(rotations, 1);
    expect(jsonDecode(store.values[key]!)['refresh'], 'r2');
    api.dispose();
  });

  testWidgets('failed restore stops automatic retries and allows account entry',
      (t) async {
    final store = saved();
    var calls = 0;
    final api = HttpOnlySessionApi(
        baseUrl: server,
        sessionStore: store,
        client: MockClient((request) async {
          if (request.url.path.endsWith('/refresh/')) calls++;
          return http.Response('{}', 503);
        }));
    await t.pumpWidget(SankofaApp(api: api));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 12));
    await t.pump(const Duration(seconds: 1));
    final afterRetry = calls;
    expect(afterRetry, 4);
    await t.pump(const Duration(minutes: 5));
    expect(calls, afterRetry);
    await t.tap(find.text('Sign in with account details'));
    await t.pump();
    expect(find.text('Sign in'), findsOneWidget);
    expect(store.values[key], isNotNull);
    await t.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });

  testWidgets(
      'startup waits for session and shows retry instead of login offline',
      (t) async {
    final store = saved();
    final response = Completer<http.Response>();
    var reachable = false;
    final api = HttpOnlySessionApi(
        baseUrl: server,
        sessionStore: store,
        client: MockClient((request) async {
          if (!reachable) return response.future;
          if (request.url.path.endsWith('/token/refresh/')) {
            return ok(
                '{"access":"a2","refresh":"r2","user":{"id":"user","capabilities":{}}}');
          }
          return ok('{"results":[]}');
        }));
    await t.pumpWidget(SankofaApp(api: api));
    expect(find.text('Opening Echo…'), findsOneWidget);
    expect(find.text('Sign in'), findsNothing);
    response.complete(http.Response('{}', 503));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Sign in'), findsNothing);
    expect(store.values, isNotEmpty);
    reachable = true;
    await t.pump(const Duration(seconds: 12));
    await t.pump();
    expect(api.signedIn, isTrue);
    await t.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });
}

// This test restores the HTTP session before the notification socket is available.
class HttpOnlySessionApi extends SankofaApi {
  HttpOnlySessionApi(
      {required super.baseUrl,
      required super.sessionStore,
      required super.client});

  @override
  WebSocketChannel openSocket(String service) =>
      throw StateError('Socket unavailable');
}

class DelayedStore extends MemorySessionStore {
  final started = Completer<void>();
  final release = Completer<void>();
  @override
  Future<void> write(String key, String value) async {
    started.complete();
    await release.future;
    await super.write(key, value);
  }
}

class DelayedLegacyStore extends DelayedStore {
  @override
  Future<void> write(String key, String value) async {
    if (key.endsWith('.legacy')) {
      await super.write(key, value);
    } else {
      values[key] = value;
    }
  }
}
