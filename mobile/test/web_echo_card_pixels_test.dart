import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sankofa_connect/community/echo_cards.dart';

Future<Uint8List> bodyPixels(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final image = (await codec.getNextFrame()).image;
  try {
    expect([image.width, image.height], [900, 1125]);
    final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final pixels = Uint8List(752 * 684);
    var i = 0;
    for (var y = 212; y < 896; y++) {
      for (var x = 74; x < 826; x++) {
        pixels[i++] = rgba.getUint8((y * image.width + x) * 4);
      }
    }
    return pixels;
  } finally {
    image.dispose();
    codec.dispose();
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  // Supply a local logo fixture through the same asset channel as production.
  binding.defaultBinaryMessenger.setMockMessageHandler('flutter/assets',
      (message) async {
    return ByteData.sublistView(base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aCfkAAAAASUVORK5CYII='));
  });
  const author = {'username': 'cardtest', 'alias': 'Echo writer'};
  Future<List<Uint8List>> cards(String body, EchoCardDesign design,
          {EchoCardFont font = EchoCardFont.clean,
          EchoCardTemplate template = EchoCardTemplate.classic}) =>
      renderEchoCards({
        'body': body,
        'creator': author,
        'created_at': '2026-12-03T00:00:00Z'
      }, design, includeDate: true, font: font, template: template);

  test('The preview and export PNG contains the author’s actual writing',
      () async {
    for (final design in EchoCardDesign.values) {
      final first = await bodyPixels(
          (await cards('Hello Echo — Aw di bodi?', design)).single);
      final second = await bodyPixels(
          (await cards('Bonjour Écho — Ça va ?', design)).single);
      var changed = 0;
      var ink = 0;
      for (var i = 0; i < first.length; i++) {
        if ((first[i] - second[i]).abs() > 30) changed++;
        if ((first[i] - design.background.red).abs() > 30) ink++;
      }
      expect(ink, greaterThan(300),
          reason: 'No visible body text on ${design.name}');
      expect(changed, greaterThan(300),
          reason: 'Changing the post must change its visible writing');
    }
  });
  test('Every page of a long written Echo contains visible text', () async {
    final pages = await cards(
        List.filled(28, 'Una kushe! Bonjour à tous.').join('\n'),
        EchoCardDesign.ink,
        font: EchoCardFont.mono,
        template: EchoCardTemplate.framed);
    expect(pages.length, greaterThan(1));
    for (final page in pages) {
      final pixels = await bodyPixels(page);
      expect(pixels.where((p) => p > 150).length, greaterThan(300));
    }
  });
}
