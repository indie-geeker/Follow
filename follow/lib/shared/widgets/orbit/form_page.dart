import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/router/mobile_navigation.dart';
import 'package:follow/shared/widgets/orbit/orbit_header_actions.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';

/// Whether settings and account tasks open as pages instead of dialogs.
bool usesFormPages(BuildContext context) =>
    !usesDesktopNavigation(MediaQuery.sizeOf(context).width);

Future<T?> openFormPage<T>(BuildContext context, WidgetBuilder builder) =>
    Navigator.of(
      context,
      rootNavigator: true,
    ).push<T>(MaterialPageRoute<T>(builder: builder));

/// A page on phones for one task, such as changing the password.
class FormPage extends StatelessWidget {
  const FormPage({
    super.key,
    required this.title,
    required this.children,
    this.hint,
    this.banner,
    this.onBack,
    this.busy = false,
    this.fill = false,
  });

  final String title;

  /// What this page does, below its title.
  final String? hint;

  /// Runs across the whole width above the rest.
  final Widget? banner;

  /// Goes back one step instead of closing the page.
  final VoidCallback? onBack;
  final List<Widget> children;

  /// Keeps the page open while something is on its way to the server.
  final bool busy;

  /// Spreads [children] over the height of the page, so that a loading, empty
  /// or failed state between the first and the last line stands in the middle.
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    final onBack = this.onBack;
    return PopScope(
      canPop: !busy && onBack == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !busy) onBack?.call();
      },
      child: Scaffold(
        backgroundColor: tokens.background,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FormPageHeader(title: title),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final bottom = MediaQuery.paddingOf(context).bottom + 24;
                    return SingleChildScrollView(
                      padding: EdgeInsets.only(bottom: bottom),
                      child: Column(
                        children: [
                          ?banner,
                          Container(
                            constraints: BoxConstraints(
                              maxWidth: 520 + recordShelfPadding * 2,
                              minHeight: fill
                                  ? math.max(0, constraints.maxHeight - bottom)
                                  : 0,
                            ),
                            padding: EdgeInsets.fromLTRB(
                              recordShelfPadding,
                              banner == null ? 10 : 24,
                              recordShelfPadding,
                              0,
                            ),
                            child: Column(
                              mainAxisAlignment: fill
                                  ? MainAxisAlignment.spaceBetween
                                  : MainAxisAlignment.start,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (hint case final hint?) ...[
                                  Text(
                                    hint,
                                    style: textTheme.bodyLarge?.copyWith(
                                      fontSize: 17,
                                      height: 24 / 17,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                  if (!fill) const SizedBox(height: 20),
                                ],
                                ...children,
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The way back, the title and the ring at the top of a page.
class FormPageHeader extends StatelessWidget {
  const FormPageHeader({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 56),
    child: Row(
      children: [
        const SizedBox(width: 8),
        BackButton(color: context.followTokens.textPrimary),
        const SizedBox(width: 6),
        Expanded(
          child: Semantics(
            container: true,
            header: true,
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                fontSize: 26,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
        const PlayerRingButton(),
        const SizedBox(width: 12),
      ],
    ),
  );
}

/// A line of text that can be ticked.
class CheckLine extends StatelessWidget {
  const CheckLine({
    super.key,
    required this.text,
    required this.checked,
    required this.onChanged,
  });

  final String text;
  final bool checked;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final onChanged = this.onChanged;
    return MergeSemantics(
      child: Semantics(
        checked: checked,
        enabled: onChanged != null,
        child: InkWell(
          borderRadius: BorderRadius.circular(tokens.radiusInput),
          onTap: onChanged == null ? null : () => onChanged(!checked),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: checked ? tokens.brandPrimary : tokens.surface,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(
                        color: checked ? tokens.brandPrimary : tokens.plankEdge,
                        width: 2,
                      ),
                    ),
                    child: checked
                        ? Icon(
                            Icons.check_rounded,
                            size: 20,
                            color: tokens.onBrandPrimary,
                          )
                        : null,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      text,
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        fontSize: 17,
                        height: 26 / 17,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
