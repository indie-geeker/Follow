import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/data/providers/lyrics_provider.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

class LyricsFailureView extends ConsumerWidget {
  final Color? foregroundColor;

  const LyricsFailureView({super.key, this.foregroundColor});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppStateView(
      kind: AppStateKind.failure,
      title: l10n.get('lyricsLoadFailed'),
      description: l10n.get('lyricsLoadFailedDesc'),
      actionLabel: l10n.get('retry'),
      onAction: () => ref.invalidate(currentTrackLyricsProvider),
      illustrationSize: 132,
    );
  }
}
