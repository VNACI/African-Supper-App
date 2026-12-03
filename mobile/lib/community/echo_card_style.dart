import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show Bidi;

import '../ui.dart';

enum EchoCardDesign {
  cream('Cream', AppColors.background, AppColors.textPrimary),
  green('Forest', Color(0xFF155744), Colors.white),
  ink('Ink', AppColors.textPrimary, Colors.white);

  const EchoCardDesign(this.label, this.background, this.foreground);
  final String label;
  final Color background, foreground;
}

const cardWidth = 900.0;
const cardHeight = 1125.0;
const cardTextWidth = 752.0;
const cardTextHeight = 684.0;
const cardBodyStyle = TextStyle(fontSize: 40, height: 1.34);

enum EchoCardFont {
  clean('Clean', null),
  editorial('Editorial', 'serif'),
  mono('Monospace', 'monospace');

  const EchoCardFont(this.label, this.family);
  final String label;
  final String? family;
}

enum EchoCardTemplate {
  classic('Classic'),
  framed('Framed'),
  journal('Journal');

  const EchoCardTemplate(this.label);
  final String label;
}

TextPainter cardTextPainter(String text, TextStyle style, {int? maxLines}) =>
    TextPainter(
        text: TextSpan(text: text, style: style),
        maxLines: maxLines,
        ellipsis: maxLines == null ? null : '…',
        textDirection: Bidi.detectRtlDirectionality(text)
            ? TextDirection.rtl
            : TextDirection.ltr);

List<String> splitEchoCardText(String text,
    {EchoCardFont font = EchoCardFont.clean}) {
  final graphemes = text.characters.toList();
  final pages = <String>[];
  var start = 0;
  while (start < graphemes.length) {
    var low = start + 1;
    var high = graphemes.length;
    var end = low;
    while (low <= high) {
      final middle = (low + high) ~/ 2;
      final painter = cardTextPainter(graphemes.sublist(start, middle).join(),
          cardBodyStyle.copyWith(fontFamily: font.family))
        ..layout(maxWidth: cardTextWidth);
      final fits = painter.height <= cardTextHeight;
      painter.dispose();
      if (fits) {
        end = middle;
        low = middle + 1;
      } else {
        high = middle - 1;
      }
    }
    if (end < graphemes.length) {
      // Prefer a word break, but preserve every original character.
      for (var i = end; i > end - 24 && i > start + 1; i--) {
        if (graphemes[i - 1].trim().isEmpty) {
          end = i;
          break;
        }
      }
    }
    pages.add(graphemes.sublist(start, end).join());
    start = end;
  }
  return pages;
}
