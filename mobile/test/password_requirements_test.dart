import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/auth/password_requirements.dart';
import 'package:sankofa_connect/screens/auth.dart';

void main() {
  test('checklist matches server rules for punctuation, case and length', () {
    expect(passwordRequirementsError('Longer With Space 9'),
        contains('One symbol'));
    expect(passwordRequirementsError('NoSymbol123'), contains('One symbol'));
    expect(passwordRequirementsError('Ocean-Breeze-33!'), isNull);
    expect(passwordRequirementsError(' ${List.filled(129, 'a').join()}A1! '),
        contains('No more than 128 characters'));
    expect(passwordRequirementsError(' shortA1! '),
        contains('At least 10 characters'));
  });

  testWidgets('signup updates requirements and submits only when all pass',
      (tester) async {
    Json? payload;
    final api = SankofaApi(
      baseUrl: 'https://sankofa.test/api/v1/',
      client: MockClient((request) async {
        if (request.method == 'HEAD') return http.Response('', 200);
        expect(request.url.path, endsWith('/email/register/'));
        payload = obj(jsonDecode(request.body));
        return http.Response(
            '{"access":"a1","refresh":"r1","user":{"id":"u1","capabilities":{}}}',
            201);
      }),
    );
    await tester.pumpWidget(MaterialApp(home: LoginPage(api: api)));
    await tester.ensureVisible(find.text('Create an account'));
    await tester.tap(find.text('Create an account'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'new@example.test');
    await tester.enterText(find.byType(TextField).at(1), 'abcdefghij1');
    await tester.pump();
    expect(find.byIcon(Icons.check_circle_outline), findsNWidgets(3));
    expect(find.byIcon(Icons.cancel_outlined), findsNWidgets(2));
    await tester.ensureVisible(find.text('Create account'));
    await tester.tap(find.text('Create account'));
    await tester.pump();
    expect(payload, isNull);
    expect(find.textContaining('Requirements still missing'), findsOneWidget);
    await tester.ensureVisible(find.byType(TextField).at(1));
    await tester.enterText(find.byType(TextField).at(1), 'Abcdefghij1!');
    await tester.pump();
    expect(find.byIcon(Icons.check_circle_outline), findsNWidgets(5));
    expect(find.byIcon(Icons.cancel_outlined), findsNothing);
    await tester.ensureVisible(find.text('Create account'));
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    expect(payload?['request_id'], isNotEmpty);
    expect(api.signedIn, true);
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });
}
