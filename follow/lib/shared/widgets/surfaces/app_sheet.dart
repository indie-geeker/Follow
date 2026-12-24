import 'package:flutter/material.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/router/mobile_navigation.dart';

/// Presents [builder] as a bottom sheet on compact layouts and as a centered
/// dialog on desktop widths. Colors, shape and drag handle come from the theme.
///
/// With [alwaysFromBottom] it rises from the bottom edge at every width.
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool alwaysFromBottom = false,
}) {
  if (!alwaysFromBottom &&
      usesDesktopNavigation(MediaQuery.sizeOf(context).width)) {
    return showDialog<T>(
      context: context,
      builder: (context) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.only(top: 20),
            child: builder(context),
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : const AnimationStyle(
            duration: Duration(milliseconds: 320),
            reverseDuration: Duration(milliseconds: 220),
          ),
    builder: builder,
  );
}

/// Standard sheet layout: title, optional subtitle, then a list of options.
class AppSheet extends StatelessWidget {
  const AppSheet({
    super.key,
    this.title,
    this.subtitle,
    this.centered = false,
    required this.children,
  });

  final String? title;
  final String? subtitle;

  /// Centers the title block, for sheets whose options are centered too.
  final bool centered;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Column(
                  crossAxisAlignment: centered
                      ? CrossAxisAlignment.center
                      : CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(title!, style: textTheme.titleLarge),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        subtitle!,
                        textAlign: centered ? TextAlign.center : null,
                        style: textTheme.bodyMedium,
                      ),
                    ],
                  ],
                ),
              ),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// One row of an [AppSheet]. A non-null [selected] marks a single-choice row.
class AppSheetOption extends StatelessWidget {
  const AppSheetOption({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool? selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    final isSelected = selected ?? false;
    return Semantics(
      inMutuallyExclusiveGroup: selected != null,
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          selected: isSelected,
          selectedTileColor: tokens.brandPrimary.withValues(alpha: 0.1),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 4,
          ),
          leading: AppIconBadge(icon: icon),
          title: Text(
            title,
            style: textTheme.titleMedium?.copyWith(
              color: isSelected ? tokens.brandPrimary : tokens.textPrimary,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          subtitle: subtitle == null
              ? null
              : Text(subtitle!, style: textTheme.bodySmall),
          trailing: isSelected
              ? Icon(Icons.check_rounded, color: tokens.brandPrimary)
              : null,
          onTap: onTap,
        ),
      ),
    );
  }
}

/// Tinted rounded icon used by settings rows and sheet options.
class AppIconBadge extends StatelessWidget {
  const AppIconBadge({super.key, required this.icon, this.color});

  final IconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final foreground = color ?? tokens.brandPrimary;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: foreground.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Icon(icon, color: foreground, size: 20),
      ),
    );
  }
}
