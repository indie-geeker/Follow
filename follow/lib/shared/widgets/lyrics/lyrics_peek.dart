import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/data/providers/lyrics_provider.dart';

/// The line being sung with the next one below it, small enough for a button.
///
/// A line too long for the width takes both rows. Lyrics without times cannot
/// follow the song, so they leave the plain "Lyrics" label, as do lyrics that
/// are loading or failed to load.
class LyricsPeek extends ConsumerWidget {
  const LyricsPeek({super.key, required this.onTap});

  final VoidCallback onTap;

  static const _currentSize = 17.0;
  static const _nextSize = 14.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final lines = ref.watch(currentTrackLyricsProvider).value;
    final index = ref.watch(currentLyricIndexProvider);

    final base = Theme.of(context).textTheme.titleMedium!;
    final secondary = base.copyWith(
      fontSize: _nextSize,
      height: 1.25,
      fontWeight: FontWeight.w400,
      color: tokens.textSecondary,
    );
    final String current;
    String? next;
    var style = base.copyWith(
      fontSize: _currentSize,
      height: 1.25,
      fontWeight: FontWeight.w500,
      color: tokens.textPrimary,
    );
    final timed =
        lines != null &&
        lines.isNotEmpty &&
        !lines.first.plainText &&
        !lines.first.instrumental;
    if (timed) {
      // Before the first line, it waits there unlit.
      final shown = index < 0 ? 0 : index;
      if (index < 0) style = style.copyWith(color: tokens.textSecondary);
      current = lines[shown].text;
      if (shown + 1 < lines.length) next = lines[shown + 1].text;
    } else {
      style = style.copyWith(fontSize: 16, color: tokens.textSecondary);
      current = l10n.get(
        lines == null || (lines.isNotEmpty && lines.first.plainText)
            ? 'lyrics'
            : lines.isEmpty
            ? 'noLyrics'
            : 'instrumentalTrack',
      );
    }

    return Semantics(
      container: true,
      button: true,
      label: l10n.get('lyrics'),
      value: timed ? current : null,
      onTap: onTap,
      excludeSemantics: true,
      // Its own surface: the ink would be drawn under the player's panel.
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(tokens.radiusCard),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            // Two rows have to fit the height of the button.
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.1,
              child: AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : tokens.motionStandard,
                child: _Rows(
                  key: ValueKey((timed ? index : null, current)),
                  current: current,
                  next: next,
                  style: style,
                  nextStyle: secondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Rows extends StatelessWidget {
  const _Rows({
    super.key,
    required this.current,
    required this.next,
    required this.style,
    required this.nextStyle,
  });

  final String current;
  final String? next;
  final TextStyle style;
  final TextStyle nextStyle;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final painter = TextPainter(
        text: TextSpan(text: current, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.maybeLocaleOf(context),
        maxLines: 1,
      )..layout(maxWidth: constraints.maxWidth);
      final wraps = painter.didExceedMaxLines;
      painter.dispose();
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            current,
            style: style,
            textAlign: TextAlign.center,
            maxLines: wraps ? 2 : 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (next != null && !wraps)
            Text(
              next!,
              style: nextStyle,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
        ],
      );
    },
  );
}
