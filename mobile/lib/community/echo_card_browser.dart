// The HTML renderer can composite paragraphs outside its bitmap. Draw the
// complete export on one browser canvas so the PNG includes the writing.
import 'dart:html' as html;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show Bidi;

import '../api.dart';
import '../ui.dart';
import 'echo_card_style.dart';

String _css(Color color) =>
    'rgba(${color.red},${color.green},${color.blue},${color.opacity})';

Future<html.ImageElement> _image(Uint8List bytes) async {
  final url = html.Url.createObjectUrlFromBlob(html.Blob([bytes]));
  try {
    final image = html.ImageElement();
    image.src = url;
    await image.decode();
    return image;
  } finally {
    html.Url.revokeObjectUrl(url);
  }
}

List<String> _lines(String text, html.CanvasRenderingContext2D ctx) {
  final result = <String>[];
  for (final paragraph in text.split(RegExp(r'\r\n|\r|\n'))) {
    if (paragraph.isEmpty) {
      result.add('');
      continue;
    }
    final chars = paragraph.characters.toList();
    var start = 0;
    while (start < chars.length) {
      var end = start;
      var lastSpace = start;
      var line = '';
      while (end < chars.length) {
        final next = line + chars[end];
        if (end > start && ctx.measureText(next).width! > cardTextWidth) break;
        line = next;
        end++;
        if (chars[end - 1].trim().isEmpty) lastSpace = end;
      }
      if (end < chars.length && lastSpace > start) end = lastSpace;
      result.add(chars.sublist(start, end).join());
      start = end;
    }
  }
  return result;
}

Future<List<Uint8List>> renderEchoCards(Json source, EchoCardDesign design,
    {required bool includeDate,
    Uint8List? avatar,
    EchoCardFont font = EchoCardFont.clean,
    EchoCardTemplate template = EchoCardTemplate.classic}) async {
  final canvas =
      html.CanvasElement(width: cardWidth.toInt(), height: cardHeight.toInt());
  final ctx = canvas.context2D;
  final family = font.family ?? 'sans-serif';
  final size = cardBodyStyle.fontSize!;
  final lineHeight = size * cardBodyStyle.height!;
  ctx.font = '${size}px $family';
  final lines = _lines(source['body'] as String, ctx);
  final perPage = (cardTextHeight / lineHeight).floor();
  final count = (lines.length / perPage).ceil();
  final creator = obj(source['creator']);
  final name = personName(creator);
  final logoData = await rootBundle.load(EchoBrand.mark);
  final logo = await _image(logoData.buffer
      .asUint8List(logoData.offsetInBytes, logoData.lengthInBytes));
  html.ImageElement? portrait;
  if (avatar != null) {
    try {
      portrait = await _image(avatar);
    } catch (_) {
      // An unreadable avatar falls back to the author's initial.
    }
  }
  void circleImage(html.ImageElement image, int x, int y, int diameter) {
    final side = math.min(image.naturalWidth, image.naturalHeight);
    ctx.save();
    ctx.beginPath();
    ctx.arc(x + diameter / 2, y + diameter / 2, diameter / 2, 0, 2 * math.pi);
    ctx.clip();
    ctx.drawImageScaledFromSource(image, (image.naturalWidth - side) / 2,
        (image.naturalHeight - side) / 2, side, side, x, y, diameter, diameter);
    ctx.restore();
  }

  void text(String value, num x, num y, num width, num px,
      {bool bold = false, String family = 'sans-serif', Color? color}) {
    final rtl = Bidi.detectRtlDirectionality(value);
    ctx
      ..font = '${bold ? 'bold ' : ''}${px}px $family'
      ..fillStyle = _css(color ?? design.foreground)
      ..direction = rtl ? 'rtl' : 'ltr'
      ..textAlign = rtl ? 'right' : 'left'
      ..textBaseline = 'middle'
      ..fillText(value, rtl ? x + width : x, y + px * .67, width);
  }

  final images = <Uint8List>[];
  final muted = design.foreground.withOpacity(.76);
  for (var page = 0; page < count; page++) {
    ctx
      ..fillStyle = _css(design.background)
      ..fillRect(0, 0, cardWidth, cardHeight)
      ..fillStyle = _css(AppColors.gold)
      ..fillRect(0, 0, cardWidth, 10);
    if (template == EchoCardTemplate.framed) {
      ctx
        ..strokeStyle = _css(design.foreground.withOpacity(.28))
        ..lineWidth = 2
        ..strokeRect(25, 26, 850, 1073);
    } else if (template == EchoCardTemplate.journal) {
      ctx
        ..fillStyle = _css(design.foreground.withOpacity(.08))
        ..fillRect(55, 43, 790, 135);
    }
    if (portrait != null) {
      circleImage(portrait, 66, 63, 96);
    } else {
      ctx
        ..fillStyle = _css(AppColors.gold)
        ..beginPath()
        ..arc(114, 111, 48, 0, 2 * math.pi)
        ..fill();
      text(name.characters.first.toUpperCase(), 100, 83, 57, 36,
          bold: true, color: AppColors.textPrimary);
    }
    text(name, 185, 64, 625, 37, bold: true);
    text('@${creator['username']}', 185, 116, 625, 27, color: muted);
    final first = page * perPage;
    final last = math.min(first + perPage, lines.length);
    for (var i = first; i < last; i++) {
      text(lines[i], 74, 212 + (i - first) * lineHeight, cardTextWidth, size,
          family: family);
    }
    ctx
      ..fillStyle = _css(design.foreground.withOpacity(.28))
      ..fillRect(74, 933, cardTextWidth, 2);
    circleImage(logo, 74, 972, 72);
    text(EchoWords.cardAttribution, 171, 972, 550, 27, bold: true);
    if (includeDate)
      text(dateLabel(source['created_at']), 171, 1014, 520, 21, color: muted);
    if (count > 1) text('${page + 1} / $count', 746, 1014, 80, 22, bold: true);
    final blob = await canvas.toBlob('image/png');
    final reader = html.FileReader();
    final done = reader.onLoadEnd.first;
    reader.readAsArrayBuffer(blob);
    await done;
    if (reader.error != null)
      throw StateError("Could not read the Echo Card image.");
    images.add(reader.result as Uint8List);
  }
  return images;
}
