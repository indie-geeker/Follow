import 'package:flutter/material.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';

const recordShelfPadding = 24.0;

/// A heading and one row of records standing on a shelf board.
class RecordShelf extends StatelessWidget {
  const RecordShelf({
    super.key,
    required this.title,
    required this.child,
    this.onOpen,
  });

  final String title;

  /// Opens the full list behind this shelf.
  final VoidCallback? onOpen;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final heading = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(
        context,
      ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w500),
    );
    return Padding(
      // Leaves room for the lip and shadow below the board.
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            // Without its own node it would be announced as the whole shelf.
            container: true,
            header: true,
            button: onOpen != null,
            label: onOpen == null
                ? title
                : AppLocalizations.of(
                    context,
                  ).format('openListNamed', {'name': title}),
            excludeSemantics: true,
            onTap: onOpen,
            child: InkWell(
              onTap: onOpen,
              borderRadius: BorderRadius.circular(tokens.radiusInput),
              child: Container(
                constraints: BoxConstraints(minHeight: tokens.minimumTapTarget),
                alignment: AlignmentDirectional.centerStart,
                padding: const EdgeInsets.symmetric(
                  horizontal: recordShelfPadding,
                ),
                child: onOpen == null
                    ? heading
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(child: heading),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 22,
                            color: tokens.textSecondary,
                          ),
                        ],
                      ),
              ),
            ),
          ),
          child,
          const ShelfPlank(),
        ],
      ),
    );
  }
}

class ShelfPlank extends StatelessWidget {
  const ShelfPlank({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    return Container(
      height: 10,
      decoration: BoxDecoration(
        color: tokens.plank,
        border: Border(top: BorderSide(color: tokens.plankEdge, width: 1.5)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: Theme.of(context).brightness == Brightness.dark
                  ? 0.4
                  : 0.1,
            ),
            offset: const Offset(0, 16),
            blurRadius: 16,
            spreadRadius: -4,
          ),
          BoxShadow(color: tokens.plankLip, offset: const Offset(0, 5)),
        ],
      ),
    );
  }
}
