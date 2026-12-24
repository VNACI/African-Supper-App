import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/connection_route.dart';

void main() {
  test('the official website can submit credentials without a health request',
      () async {
    var probes = 0;
    final route = EchoConnectionRoute(MockClient((_) async {
      probes++;
      return http.Response('', 503);
    }), preferWebsite: true);
    expect(await route.select(), EchoConnectionRoute.website);
    expect(
        route
            .transport(EchoConnectionRoute.direct.resolve('auth/email/login/'))
            .host,
        EchoConnectionRoute.website.host);
    expect(probes, 0);
  });
  testWidgets('blocked primary, slow alternative: sends credentials once',
      (tester) async {
    final delayed = Completer<http.Response>();
    final primary = Completer<http.Response>();
    final posts = <Uri>[];
    final probeHeaders = <Map<String, String>>[];
    final api = SankofaApi(
        baseUrl: EchoConnectionRoute.direct.toString(),
        client: MockClient((request) async {
          if (request.method == 'GET') {
            probeHeaders.add(request.headers);
            return request.url.host == EchoConnectionRoute.direct.host
                ? primary.future
                : delayed.future;
          }
          posts.add(request.url);
          return http.Response(
              jsonEncode({
                'user': {'id': 'qa', 'capabilities': {}},
                'access': 'a',
                'refresh': 'r'
              }),
              200);
        }));
    final warm = api.warmUp();
    final login =
        api.authenticate('auth/email/login/', {'password': 'synthetic'});
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 14));
    expect(posts, isEmpty);
    delayed.complete(http.Response(
        '{"status":"ok","service":"sankofa-connect-backend"}', 200));
    await tester.pump();
    await Future.wait([warm, login]);
    expect(api.signedIn, true);
    expect(probeHeaders.length, 2);
    expect(probeHeaders.any((h) => h.containsKey('authorization')), false);
    expect(posts.single.host, EchoConnectionRoute.website.host);
    primary.complete(http.Response('', 503));
    await tester.pump();
    api.dispose();
  });

  testWidgets(
      'both routes stalled: reports failure and never posts credentials',
      (tester) async {
    final stuck = Completer<http.Response>();
    var visits = 0;
    final api = SankofaApi(
        baseUrl: EchoConnectionRoute.direct.toString(),
        client: MockClient((r) async {
          visits++;
          expect(r.method, 'GET');
          return stuck.future;
        }));
    final result = expectLater(
        api.authenticate('auth/email/register/', {'request_id': 'same'},
            newAccount: true),
        throwsA(isA<ApiConnectionException>()));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 46));
    await result;
    await tester.pump(const Duration(minutes: 4));
    expect(visits, 2);
    expect(api.signedIn, false);
    stuck.complete(http.Response('', 503));
    await tester.pump();
    api.dispose();
  });
}
