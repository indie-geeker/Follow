import 'package:flutter/material.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';

/// One line of a settings folder on phones.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.color,
    this.showArrow = true,
    this.onTap,
    this.switchedOn,
    this.onSwitched,
  });

  /// An icon, or something up to 40 wide in its place.
  final Widget leading;
  final String title;
  final String? subtitle;

  /// Of the icon and the title, when they should stand out.
  final Color? color;
  final bool showArrow;
  final VoidCallback? onTap;

  /// Shows a switch at the end of the row.
  final bool? switchedOn;
  final ValueChanged<bool>? onSwitched;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    final color = this.color ?? tokens.textPrimary;
    final switchedOn = this.switchedOn;
    final onSwitched = this.onSwitched;
    final onTap = switchedOn != null && onSwitched != null
        ? () => onSwitched(!switchedOn)
        : this.onTap;
    return MergeSemantics(
      child: Semantics(
        button: onTap != null && switchedOn == null,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 62),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
              child: Row(
                children: [
                  ExcludeSemantics(
                    child: SizedBox(
                      width: 40,
                      child: Center(
                        child: IconTheme.merge(
                          data: IconThemeData(color: color, size: 24),
                          child: leading,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: textTheme.titleMedium?.copyWith(
                            fontSize: 18,
                            height: 23 / 18,
                            fontWeight: FontWeight.w500,
                            color: color,
                          ),
                        ),
                        if (subtitle case final subtitle?)
                          Text(
                            subtitle,
                            style: textTheme.bodyMedium?.copyWith(
                              fontSize: 15,
                              height: 20 / 15,
                              color: tokens.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (switchedOn != null) ...[
                    const SizedBox(width: 16),
                    Switch(
                      value: switchedOn,
                      onChanged: onSwitched,
                      trackOutlineColor: const WidgetStatePropertyAll(
                        Colors.transparent,
                      ),
                      activeTrackColor: tokens.brandPrimary,
                      activeThumbColor: tokens.onBrandPrimary,
                      inactiveTrackColor: tokens.outline,
                      inactiveThumbColor: tokens.textSecondary,
                    ),
                  ] else if (showArrow && onTap != null) ...[
                    const SizedBox(width: 16),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: tokens.textSecondary,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
