import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../ui.dart';
import 'echo_card_style.dart';

Future<ui.Image> _decode(Uint8List bytes, int width) async {
  final codec = await ui.instantiateImageCodec(bytes, targetWidth: width);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

Future<List<Uint8List>> renderEchoCards(Json source, EchoCardDesign design,
    {required bool includeDate,
    Uint8List? avatar,
    EchoCardFont font = EchoCardFont.clean,
    EchoCardTemplate template = EchoCardTemplate.classic}) async {
  final pages = splitEchoCardText(source['body'] as String, font: font);
  final creator = obj(source['creator']);
  final username = '@${creator['username']}';
  final name = personName(creator);
  final logo = await _decode(
      (await rootBundle.load(EchoBrand.mark)).buffer.asUint8List(), 96);
  ui.Image? portrait;
  try {
    if (avatar != null) {
      try {
        portrait = await _decode(avatar, 116);
      } catch (_) {}
    }
    final results = <Uint8List>[];
    for (var i = 0; i < pages.length; i++) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final paint = Paint()..isAntiAlias = true;
      canvas.drawColor(design.background, BlendMode.src);
      canvas.drawRect(const Rect.fromLTWH(0, 0, cardWidth, 10),
          paint..color = AppColors.gold);
      if (template == EchoCardTemplate.framed) {
        canvas.drawRRect(
            RRect.fromRectAndRadius(const Rect.fromLTWH(25, 26, 850, 1073),
                const Radius.circular(28)),
            Paint()
              ..color = design.foreground.withOpacity(.28)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2);
      }
      if (template == EchoCardTemplate.journal) {
        canvas.drawRRect(
            RRect.fromRectAndRadius(const Rect.fromLTWH(55, 43, 790, 135),
                const Radius.circular(20)),
            Paint()..color = design.foreground.withOpacity(.08));
      }
      const face = Rect.fromLTWH(66, 63, 96, 96);
      canvas.save();
      canvas.clipPath(Path()..addOval(face));
      canvas.drawRect(face, paint..color = AppColors.gold);
      if (portrait != null) {
        final side =
            portrait.width < portrait.height ? portrait.width : portrait.height;
        canvas.drawImageRect(
            portrait,
            Rect.fromCenter(
                center: Offset(portrait.width / 2, portrait.height / 2),
                width: side.toDouble(),
                height: side.toDouble()),
            face,
            paint);
      }
      canvas.restore();

      void label(String text, double x, double y, double maxWidth, double size,
          {bool bold = false, int? maxLines = 1, Color? color}) {
        final painter = cardTextPainter(
            text,
            TextStyle(
                color: color ?? design.foreground,
                fontFamily: maxLines == null ? font.family : null,
                fontSize: size,
                height: 1.34,
                fontWeight: bold ? FontWeight.w700 : FontWeight.normal),
            maxLines: maxLines)
          ..layout(minWidth: maxWidth, maxWidth: maxWidth);
        painter.paint(canvas, Offset(x, y));
        painter.dispose();
      }

      final muted = design.foreground.withOpacity(.76);
      if (portrait == null)
        label(name.characters.first.toUpperCase(), 100, 83, 57, 36,
            bold: true, color: AppColors.textPrimary);
      label(name, 185, 64, 625, 37, bold: true);
      label(username, 185, 116, 625, 27, color: muted);
      label(pages[i], 74, 212, cardTextWidth, cardBodyStyle.fontSize!,
          maxLines: null);
      canvas.drawRect(const Rect.fromLTWH(74, 933, cardTextWidth, 2),
          paint..color = muted.withOpacity(.28));
      const mark = Rect.fromLTWH(74, 972, 72, 72);
      canvas.save();
      canvas.clipPath(Path()..addOval(mark));
      canvas.drawImageRect(
          logo,
          Rect.fromLTWH(0, 0, logo.width.toDouble(), logo.height.toDouble()),
          mark,
          Paint()..filterQuality = FilterQuality.medium);
      canvas.restore();
      label(EchoWords.cardAttribution, 171, 972, 550, 27, bold: true);
      if (includeDate)
        label(dateLabel(source['created_at']), 171, 1014, 520, 21,
            color: muted);
      if (pages.length > 1)
        label('${i + 1} / ${pages.length}', 746, 1014, 80, 22, bold: true);
      final picture = recorder.endRecording();
      try {
        final image =
            await picture.toImage(cardWidth.toInt(), cardHeight.toInt());
        try {
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          results.add(png!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      } finally {
        picture.dispose();
      }
    }
    return results;
  } finally {
    logo.dispose();
    portrait?.dispose();
  }
}
