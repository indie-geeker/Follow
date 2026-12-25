import 'package:flutter/material.dart';

final _uprightCharacter = RegExp(
  r'[\u2E80-\u9FFF\uAC00-\uD7AF\uF900-\uFAFF\uFF01-\uFF60]',
);

/// Splits [title] into single upright characters (Chinese, Japanese, Korean)
/// and runs of everything else, which are read turned on their side.
List<({String text, bool upright})> splitVerticalTitle(String title) {
  final parts = <({String text, bool upright})>[];
  final run = StringBuffer();
  void endRun() {
    final text = run.toString().trim();
    if (text.isNotEmpty) parts.add((text: text, upright: false));
    run.clear();
  }

  for (final character in title.characters) {
    if (_uprightCharacter.hasMatch(character)) {
      endRun();
      parts.add((text: character, upright: true));
    } else {
      run.write(character);
    }
  }
  endRun();
  return parts;
}

/// A title set from top to bottom, as on the spine of a record sleeve.
class VerticalTitle extends StatelessWidget {
  const VerticalTitle(this.title, {super.key, required this.style});

  final String title;
  final TextStyle style;

  Widget _turned(String text) => RotatedBox(
    quarterTurns: 1,
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      softWrap: false,
      style: style,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final parts = splitVerticalTitle(title);
    if (!parts.any((part) => part.upright)) {
      return Align(
        alignment: Alignment.topCenter,
        child: _turned(title.trim()),
      );
    }

    final characterStyle = style.copyWith(height: 1.15);
    final scaler = MediaQuery.textScalerOf(context);
    double lengthOf(({String text, bool upright}) part) {
      final painter = TextPainter(
        text: TextSpan(text: part.text, style: characterStyle),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final length = part.upright ? painter.height : painter.width + 4;
      painter.dispose();
      return length;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final lengths = parts.map(lengthOf).toList();
        final total = lengths.fold(0.0, (sum, length) => sum + length);
        final fits = total <= constraints.maxHeight;
        final markLength = lengthOf((text: '…', upright: true));
        var left = constraints.maxHeight - (fits ? 0 : markLength);
        final children = <Widget>[];
        for (final (index, part) in parts.indexed) {
          final length = lengths[index];
          if (length > left && !fits) {
            // A long run can still show its start; a character cannot.
            if (!part.upright && left > markLength * 2) {
              children.add(
                SizedBox(height: left + markLength, child: _turned(part.text)),
              );
            } else {
              children.add(_turned('…'));
            }
            break;
          }
          left -= length;
          children.add(
            part.upright
                ? Text(part.text, style: characterStyle)
                : SizedBox(height: length, child: _turned(part.text)),
          );
        }
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.topCenter,
            maxHeight: double.infinity,
            child: Column(mainAxisSize: MainAxisSize.min, children: children),
          ),
        );
      },
    );
  }
}
