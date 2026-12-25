import 'package:flutter/material.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/shared/widgets/orbit/spinning.dart';
import 'package:follow/shared/widgets/surfaces/app_sheet.dart';

/// Asks before something that cannot be undone. True only for a clear yes.
///
/// With an [action] the sheet stays open and shows that it is busy until the
/// action is done.
Future<bool> confirmInSheet(
  BuildContext context, {
  required String title,
  required String text,
  required String confirmLabel,
  Future<void> Function()? action,
}) async =>
    await showAppSheet<bool>(
      context,
      builder: (context) => _ConfirmSheet(
        title: title,
        text: text,
        confirmLabel: confirmLabel,
        action: action,
      ),
    ) ??
    false;

class _ConfirmSheet extends StatefulWidget {
  const _ConfirmSheet({
    required this.title,
    required this.text,
    required this.confirmLabel,
    required this.action,
  });

  final String title;
  final String text;
  final String confirmLabel;
  final Future<void> Function()? action;

  @override
  State<_ConfirmSheet> createState() => _ConfirmSheetState();
}

class _ConfirmSheetState extends State<_ConfirmSheet> {
  bool _busy = false;

  Future<void> _confirm() async {
    if (_busy) return;
    if (widget.action case final action?) {
      setState(() => _busy = true);
      try {
        await action();
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
    // Signing out may already have taken the page below away.
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AppSheet(
      title: widget.title,
      subtitle: widget.text,
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: PillButtons(
            confirmLabel: widget.confirmLabel,
            busy: _busy,
            onCancel: () => Navigator.pop(context),
            onConfirm: _confirm,
          ),
        ),
      ],
    ),
  );
}

ButtonStyle _pillStyle(BuildContext context) => ButtonStyle(
  minimumSize: const WidgetStatePropertyAll(Size(0, 52)),
  shape: const WidgetStatePropertyAll(StadiumBorder()),
  padding: const WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: 16, vertical: 10),
  ),
  textStyle: WidgetStatePropertyAll(
    Theme.of(context).textTheme.titleMedium?.copyWith(
      fontSize: 18,
      fontWeight: FontWeight.w500,
    ),
  ),
);

/// The main button of a page or sheet.
class MainPill extends StatelessWidget {
  const MainPill({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;

  /// Shows a turning record and ignores further taps.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    return FilledButton(
      style: _pillStyle(context).merge(
        FilledButton.styleFrom(
          disabledBackgroundColor: tokens.outline,
          disabledForegroundColor: tokens.textSecondary,
        ),
      ),
      onPressed: busy ? () {} : onPressed,
      child: _PillLabel(
        label: label,
        leading: busy
            ? RecordSpinner(
                disc: tokens.onBrandPrimary,
                lines: tokens.brandPrimary,
              )
            : null,
      ),
    );
  }
}

/// A quieter button beside or below a [MainPill].
class OutlinedPill extends StatelessWidget {
  const OutlinedPill({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.busy = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    return OutlinedButton(
      style: _pillStyle(context).merge(
        OutlinedButton.styleFrom(
          foregroundColor: tokens.textPrimary,
          side: BorderSide(color: tokens.plankEdge, width: 1.5),
        ),
      ),
      onPressed: busy ? () {} : onPressed,
      child: _PillLabel(
        label: label,
        leading: busy
            ? RecordSpinner(disc: tokens.background, lines: tokens.textPrimary)
            : icon == null
            ? null
            : Icon(icon, size: 22),
      ),
    );
  }
}

class _PillLabel extends StatelessWidget {
  const _PillLabel({required this.label, this.leading});

  final String label;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final text = Text(label, textAlign: TextAlign.center);
    final leading = this.leading;
    if (leading == null) return text;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        leading,
        const SizedBox(width: 10),
        Flexible(child: text),
      ],
    );
  }
}

/// Cancel and one main action, side by side.
class PillButtons extends StatelessWidget {
  const PillButtons({
    super.key,
    required this.confirmLabel,
    required this.onCancel,
    required this.onConfirm,
    this.busy = false,
  });

  final String confirmLabel;
  final VoidCallback? onCancel;
  final VoidCallback? onConfirm;
  final bool busy;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: OutlinedPill(
          label: AppLocalizations.of(context).get('cancel'),
          onPressed: busy ? null : onCancel,
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: MainPill(label: confirmLabel, busy: busy, onPressed: onConfirm),
      ),
    ],
  );
}
