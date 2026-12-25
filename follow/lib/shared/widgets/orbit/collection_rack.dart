import 'package:flutter/material.dart';
import 'package:follow/data/models/track.dart';
import 'package:follow/shared/widgets/orbit/record_rack.dart';

/// The rack at the top of an artist's or playlist's page.
class CollectionRack extends StatelessWidget {
  const CollectionRack({
    super.key,
    required this.tracks,
    required this.openIndex,
    required this.onOpenChanged,
    required this.onPlay,
    required this.onOptions,
    this.leading,
    this.leadingExtent = 0,
  });

  final List<Track> tracks;
  final int openIndex;
  final RecordCallback onOpenChanged;
  final RecordCallback onPlay;
  final RecordCallback onOptions;
  final Widget? leading;
  final double leadingExtent;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: RecordRack(
      size: RecordRackSize.large,
      tracks: tracks,
      initialOpenIndex: openIndex,
      onOpenChanged: onOpenChanged,
      onPlay: onPlay,
      onOptions: onOptions,
      leading: leading,
      leadingExtent: leadingExtent,
    ),
  );
}
