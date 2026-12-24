import 'dart:convert';
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';

void main() {
  test('rejects foreign pagination and media URLs before sending credentials',
      () async {
    var count = 0;
    final api = SankofaApi(
        baseUrl: 'https://sankofa.test/api/v1/',
        client: MockClient((r) async {
          count++;
          return http.Response('{}', 200);
        }));
    expect(() => api.resolve('https://other.test/api/v1/posts/'),
        throwsA(isA<ApiException>()));
    expect(() => api.resolve('/admin/'), throwsA(isA<ApiException>()));
    expect(() => api.resolve('https://user:pass@sankofa.test/api/v1/'),
        throwsA(isA<ApiException>()));
    expect(count, 0);
    api.dispose();
  });
  test('rotates once and retries an expired authenticated request', () async {
    var refreshes = 0;
    final requests = <http.Request>[];
    final api = SankofaApi(
        baseUrl: 'https://sankofa.test/api/v1/',
        client: MockClient((r) async {
          requests.add(r);
          if (r.url.path.endsWith('/login/'))
            return http.Response(
                jsonEncode({'access': 'old', 'refresh': 'refresh1'}), 200);
          if (r.url.path.endsWith('/me/'))
            return http.Response('{"id":"user"}', 200);
          if (r.url.path.endsWith('/token/refresh/')) {
            refreshes++;
            expect(r.headers.containsKey('Authorization'), false);
            return http.Response('{"access":"new","refresh":"refresh2"}', 200);
          }
          if (r.headers['Authorization'] == 'Bearer old')
            return http.Response('{"detail":"expired"}', 401);
          return http.Response('[]', 200);
        }));
    await api.authenticate(
        'auth/login/', {'phone_number': '+23276000000', 'password': 'secret'});
    await api.request('contacts/');
    expect(refreshes, 1);
    expect(requests.last.headers['Authorization'], 'Bearer new');
    expect(requests.first.headers.containsKey('Authorization'), false);
    api.dispose();
  });
  test('revoked refresh clears the signed-in session', () async {
    final api = SankofaApi(
        baseUrl: 'https://sankofa.test/api/v1/',
        client: MockClient((r) async {
          if (r.url.path.endsWith('/login/'))
            return http.Response('{"access":"a","refresh":"r"}', 200);
          if (r.url.path.endsWith('/me/'))
            return http.Response('{"id":"user"}', 200);
          return http.Response('{"detail":"Revoked"}', 401);
        }));
    await api.authenticate('auth/login/', {});
    expect(api.signedIn, true);
    await expectLater(api.request('contacts/'), throwsA(isA<ApiException>()));
    expect(api.signedIn, false);
    expect(api.me, isEmpty);
    api.dispose();
  });
  test(
      'surfaces field validation errors and does not retry writes on server errors',
      () async {
    var calls = 0;
    final api = SankofaApi(
        baseUrl: 'https://sankofa.test/api/v1/',
        client: MockClient((r) async {
          calls++;
          return http.Response('{"quantity":["Insufficient stock."]}', 400);
        }));
    await expectLater(
        api.request('orders/', method: 'POST', data: {'quantity': 3}),
        throwsA(isA<ApiException>().having(
            (e) => e.message, 'message', contains('Insufficient stock'))));
    expect(calls, 1);
    api.dispose();
  });
  test('retries safe reads after a failed connection and a warming server',
      () async {
    var requests = 0;
    final api = SankofaApi(
      baseUrl: 'https://sankofa.test/api/v1/',
      client: MockClient((request) async {
        requests++;
        if (request.url.path.endsWith('/warm/') && requests == 1) {
          return http.Response('', 503);
        }
        if (request.url.path.endsWith('/unstable/') && requests == 3) {
          throw http.ClientException('Connection reset');
        }
        return http.Response('{"ok":true}', 200);
      }),
    );
    expect(obj(await api.request('warm/'))['ok'], true);
    expect(obj(await api.request('unstable/'))['ok'], true);
    expect(requests, 4);
    api.dispose();
  });

  test('ambiguous writes are sent once', () async {
    var requests = 0;
    final api = SankofaApi(
      baseUrl: 'https://sankofa.test/api/v1/',
      client: MockClient((_) async {
        requests++;
        return http.Response('', 504);
      }),
    );
    await expectLater(api.request('orders/', method: 'POST'),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 504)));
    expect(requests, 1);
    api.dispose();
  });

  test('normalizes array and paginated responses', () {
    expect(
        rows([
          {'id': 'a'}
        ]).single['id'],
        'a');
    expect(
        rows({
          'results': [
            {'id': 'b'}
          ],
          'next': null
        }).single['id'],
        'b');
  });
  test('in-flight refresh cannot restore a signed-out session', () async {
    final started = Completer<void>();
    final response = Completer<http.Response>();
    final api = SankofaApi(
        baseUrl: 'https://sankofa.test/api/v1/',
        client: MockClient((r) async {
          if (r.url.path.endsWith('/login/'))
            return http.Response('{"access":"a","refresh":"r"}', 200);
          if (r.url.path.endsWith('/me/'))
            return http.Response('{"id":"user"}', 200);
          if (r.url.path.endsWith('/token/refresh/')) {
            started.complete();
            return response.future;
          }
          return http.Response('{"detail":"Expired"}', 401);
        }));
    await api.authenticate('auth/login/', {});
    final request = api.request('contacts/');
    final assertion = expectLater(request, throwsA(isA<ApiException>()));
    await started.future;
    api.clear();
    response.complete(
        http.Response('{"access":"new","refresh":"new-refresh"}', 200));
    await assertion;
    expect(api.signedIn, false);
    api.dispose();
  });
  test('WebSocket URL stays on the configured secure origin', () async {
    final api = SankofaApi(
        baseUrl: 'https://sankofa.test/api/v1/',
        client: MockClient((r) async {
          if (r.url.path.endsWith('/login/'))
            return http.Response('{"access":"access","refresh":"r"}', 200);
          return http.Response('{"id":"user"}', 200);
        }));
    await api.authenticate('auth/login/', {});
    final socket = await api.messagingSocket();
    expect(socket.scheme, 'wss');
    expect(socket.host, 'sankofa.test');
    expect(socket.path, '/ws/messaging/');
    expect(socket.queryParameters['token'], 'access');
    api.dispose();
  });
  test('decodes UTF-8 names and messages without a response charset', () async {
    final api = SankofaApi(
        baseUrl: 'https://sankofa.test/api/v1/',
        client: MockClient((r) async => http.Response.bytes(
            utf8.encode('{"name":"Aminata · Demo","body":"Let’s meet 👋"}'),
            200,
            headers: {'content-type': 'application/json'})));
    final data = await api.request('profiles/me/');
    expect(data['name'], 'Aminata · Demo');
    expect(data['body'], 'Let’s meet 👋');
    api.dispose();
  });
}
