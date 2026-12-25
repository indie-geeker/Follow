import 'package:flutter/material.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/shared/widgets/loading/app_content_skeleton.dart';
import 'package:follow/shared/widgets/orbit/orbit_header_actions.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';

/// A page with something standing on a shelf at the top and songs below it.
class ShelfPage extends StatelessWidget {
  const ShelfPage({
    super.key,
    this.bodyKey,
    required this.stage,
    required this.heading,
    this.actions = const [],
    this.slivers = const [],
    this.message,
    this.loading = false,
    this.onRefresh,
  });

  final GlobalKey<ShelfBodyState>? bodyKey;
  final Widget stage;
  final Widget heading;

  /// Buttons after the ring in the header.
  final List<Widget> actions;
  final List<Widget> slivers;
  final Widget? message;
  final bool loading;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    return Scaffold(
      backgroundColor: tokens.background,
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            SizedBox(
              height: 56,
              child: Row(
                children: [
                  const SizedBox(width: 8),
                  BackButton(color: tokens.textPrimary),
                  const Spacer(),
                  const PlayerRingButton(),
                  if (actions.isNotEmpty) const SizedBox(width: 6),
                  ...actions,
                  const SizedBox(width: 12),
                ],
              ),
            ),
            Expanded(
              child: ShelfBody(
                key: bodyKey,
                stage: stage,
                heading: heading,
                slivers: slivers,
                message: message,
                loading: loading,
                onRefresh: onRefresh,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Something standing on a shelf, with songs below it.
///
/// The shelf stays in place while the songs scroll. On a small screen, or with
/// large text, everything scrolls together instead.
class ShelfBody extends StatefulWidget {
  const ShelfBody({
    super.key,
    required this.stage,
    this.heading,
    this.slivers = const [],
    this.message,
    this.loading = false,
    this.onRefresh,
  });

  /// What stands on the shelf.
  final Widget stage;
  final Widget? heading;

  /// The list of songs.
  final List<Widget> slivers;

  /// Takes the place of the songs when there are none to show.
  final Widget? message;
  final bool loading;

  /// Null while pulling down should not reload the page.
  final Future<void> Function()? onRefresh;

  @override
  State<ShelfBody> createState() => ShelfBodyState();
}

class ShelfBodyState extends State<ShelfBody> {
  final _scroll = ScrollController();
  bool _shelfStays = true;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Scrolls the songs to [offset], unless that would move the shelf away.
  void showSongsAt(double offset) {
    if (!_shelfStays || !_scroll.hasClients) return;
    final target = offset.clamp(0.0, _scroll.position.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(target);
    } else {
      _scroll.animateTo(
        target,
        duration: context.followTokens.motionStandard,
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final heading = widget.heading;
    final message = widget.message;
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        widget.stage,
        const ShelfPlank(),
        if (heading == null)
          const SizedBox(height: 16)
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(
              recordShelfPadding,
              20,
              recordShelfPadding,
              18,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 60),
              child: Center(child: heading),
            ),
          ),
        Container(height: 1.5, color: context.followTokens.outline),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        _shelfStays =
            constraints.maxHeight >= 560 &&
            MediaQuery.textScalerOf(context).scale(18) <= 18 * 1.3;
        final list = CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (!_shelfStays) SliverToBoxAdapter(child: head),
            if (message != null)
              _shelfStays
                  ? SliverFillRemaining(child: message)
                  : SliverToBoxAdapter(child: message)
            else if (widget.loading)
              const SliverPadding(
                padding: EdgeInsets.all(recordShelfPadding),
                sliver: SliverToBoxAdapter(
                  child: AppContentSkeleton(itemHeight: 46),
                ),
              )
            else
              ...widget.slivers,
            SliverPadding(
              padding: EdgeInsets.only(
                bottom: message == null || !_shelfStays
                    ? MediaQuery.paddingOf(context).bottom + 24
                    : 0,
              ),
            ),
          ],
        );
        final onRefresh = widget.onRefresh;
        final songs = onRefresh == null
            ? list
            : RefreshIndicator(onRefresh: onRefresh, child: list);
        return _shelfStays
            ? Column(
                children: [
                  head,
                  Expanded(child: songs),
                ],
              )
            : songs;
      },
    );
  }
}

/// Says why there are no songs, in the place where they would be.
class ShelfMessage extends StatelessWidget {
  const ShelfMessage({super.key, required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(
        horizontal: recordShelfPadding,
        vertical: 26,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: textTheme.headlineSmall?.copyWith(
              fontSize: 24,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            text,
            style: textTheme.bodyLarge?.copyWith(
              fontSize: 17,
              color: context.followTokens.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// The round button that plays everything on the page.
class PlayAllButton extends StatelessWidget {
  const PlayAllButton({super.key, this.size = 60, required this.onPressed});

  final double size;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    return IconButton(
      tooltip: AppLocalizations.of(context).get('playAll'),
      style: IconButton.styleFrom(
        fixedSize: Size.square(size),
        backgroundColor: tokens.brandPrimary,
        foregroundColor: tokens.onBrandPrimary,
      ),
      iconSize: size * 0.6,
      icon: const Icon(Icons.play_arrow_rounded),
      onPressed: onPressed,
    );
  }
}

/// How many songs a list has, with a button that plays all of them.
class PlayAllRow extends StatelessWidget {
  const PlayAllRow({super.key, required this.count, required this.onPlay});

  final int count;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The button beside it already says so.
              ExcludeSemantics(
                child: Text(
                  l10n.get('playAll'),
                  style: textTheme.titleLarge?.copyWith(
                    fontSize: 20,
                    height: 26 / 20,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Semantics(
                container: true,
                child: Text(
                  count == 1
                      ? l10n.get('trackCountSong')
                      : l10n.format('trackCountSongs', {'count': '$count'}),
                  style: textTheme.bodyLarge?.copyWith(
                    fontSize: 16,
                    height: 22 / 16,
                    color: context.followTokens.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        PlayAllButton(size: 52, onPressed: onPlay),
      ],
    );
  }
}

/// The name of what stands on the shelf, with a button that plays all of it.
class ShelfHeading extends StatelessWidget {
  const ShelfHeading({
    super.key,
    required this.title,
    this.subtitle,
    this.subtitleLines = 1,
    this.songCount,
    this.onPlayAll,
  });

  final String title;
  final String? subtitle;
  final int subtitleLines;

  /// Null until the songs are known.
  final int? songCount;
  final VoidCallback? onPlayAll;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    final secondary = textTheme.bodyLarge?.copyWith(
      fontSize: 17,
      height: 24 / 17,
      color: tokens.textSecondary,
    );
    final count = songCount;
    return Row(
      children: [
        Expanded(
          // Read on their own, from the top, before the button beside them.
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  container: true,
                  header: true,
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.headlineMedium?.copyWith(
                      fontSize: 28,
                      height: 34 / 28,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                if (subtitle?.isNotEmpty ?? false)
                  Semantics(
                    container: true,
                    child: Text(
                      subtitle!,
                      maxLines: subtitleLines,
                      overflow: TextOverflow.ellipsis,
                      style: secondary,
                    ),
                  ),
                if (count != null)
                  Semantics(
                    container: true,
                    child: Text(
                      count == 1
                          ? l10n.get('trackCountSong')
                          : l10n.format('trackCountSongs', {'count': '$count'}),
                      style: secondary,
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (onPlayAll != null) ...[
          const SizedBox(width: 16),
          PlayAllButton(onPressed: onPlayAll!),
        ],
      ],
    );
  }
}
