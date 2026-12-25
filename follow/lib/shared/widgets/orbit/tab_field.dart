import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/shared/widgets/orbit/folder.dart';

/// A text field whose label is the tab of a folder.
class TabField extends StatefulWidget {
  const TabField({
    super.key,
    required this.label,
    required this.controller,
    this.semanticLabel,
    this.icon,
    this.hintText,
    this.error,
    this.errorColor,
    this.invalid = false,
    this.validator,
    this.readOnly = false,
    this.obscured,
    this.onToggleObscured,
    this.keyboardType,
    this.textInputAction,
    this.autofillHints,
    this.maxLength,
    this.lines = 1,
    this.trailing,
    this.onChanged,
    this.onSubmitted,
  });

  final String label;

  /// What a screen reader calls the field when the tab says something else.
  final String? semanticLabel;
  final TextEditingController controller;
  final IconData? icon;
  final String? hintText;
  final String? error;

  /// Colours the outline as well while something is wrong. Null leaves the
  /// outline alone and shows the message in the usual colour.
  final Color? errorColor;

  /// Marks the field as wrong without a message of its own.
  final bool invalid;

  /// Checked together with the [Form] around this field.
  final FormFieldValidator<String>? validator;
  final bool readOnly;

  /// Whether a password is hidden. Null for a field that is no password.
  final bool? obscured;

  /// Adds the button that shows or hides the password.
  final VoidCallback? onToggleObscured;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final int? maxLength;

  /// How many lines of text show at once.
  final int lines;

  /// Stands at the end of the field.
  final Widget? trailing;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<TabField> createState() => _TabFieldState();
}

class _TabFieldState extends State<TabField> {
  /// Passed over by "next" while nothing can be typed into it.
  late final _focus = FocusNode(skipTraversal: widget.readOnly);

  /// Passed over, so "next" on the keyboard leads to the next field.
  final _eyeFocus = FocusNode(skipTraversal: true);

  @override
  void initState() {
    super.initState();
    _focus.addListener(_repaint);
  }

  @override
  void didUpdateWidget(TabField oldWidget) {
    super.didUpdateWidget(oldWidget);
    _focus.skipTraversal = widget.readOnly;
  }

  void _repaint() => setState(() {});

  @override
  void dispose() {
    _focus.dispose();
    _eyeFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    final obscured = widget.obscured;
    final toggle = widget.onToggleObscured;
    final style = textTheme.titleMedium?.copyWith(
      fontSize: 18,
      fontWeight: FontWeight.w500,
      color: tokens.textPrimary,
    );

    return FormField<String>(
      validator: (_) => widget.validator?.call(widget.controller.text),
      builder: (field) {
        final error = widget.error ?? field.errorText;
        final wrong = widget.invalid || error != null;
        final line = wrong && widget.errorColor != null
            ? widget.errorColor!
            : _focus.hasFocus
            ? tokens.brandPrimary
            : tokens.plankEdge;
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Folder(
                lineColor: line,
                tab: ExcludeSemantics(
                  child: Text(
                    widget.label,
                    style: textTheme.bodyLarge?.copyWith(
                      fontSize: 16,
                      height: 21 / 16,
                      fontWeight: FontWeight.w500,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 56),
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    border: Border.all(color: line, width: 1.5),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(4),
                      bottom: Radius.circular(12),
                    ),
                  ),
                  child: Row(
                    children: [
                      if (widget.icon case final icon?)
                        Padding(
                          padding: const EdgeInsets.only(left: 14),
                          child: Icon(icon, color: tokens.textSecondary),
                        ),
                      Expanded(
                        child: MergeSemantics(
                          child: Semantics(
                            label: widget.semanticLabel ?? widget.label,
                            child: TextField(
                              controller: widget.controller,
                              focusNode: _focus,
                              readOnly: widget.readOnly,
                              minLines: widget.lines,
                              maxLines: widget.lines,
                              obscureText: obscured ?? false,
                              // The usual dot is tiny in this font.
                              obscuringCharacter: '●',
                              autocorrect: false,
                              enableSuggestions: false,
                              keyboardType: widget.keyboardType,
                              textInputAction: widget.textInputAction,
                              autofillHints: widget.autofillHints,
                              inputFormatters: [
                                if (widget.maxLength != null)
                                  LengthLimitingTextInputFormatter(
                                    widget.maxLength,
                                  ),
                              ],
                              style: style,
                              onChanged: (value) {
                                // Follows along once a mistake was pointed out.
                                if (field.hasError) field.validate();
                                widget.onChanged?.call(value);
                              },
                              onSubmitted: widget.onSubmitted,
                              decoration: InputDecoration(
                                isDense: true,
                                filled: false,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 14,
                                ),
                                hintText: widget.hintText,
                                hintStyle: style?.copyWith(
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (obscured != null && toggle != null) ...[
                        IconButton(
                          focusNode: _eyeFocus,
                          tooltip: l10n.get(
                            obscured ? 'showPassword' : 'hidePassword',
                          ),
                          color: tokens.textSecondary,
                          icon: Icon(
                            obscured
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                          onPressed: toggle,
                        ),
                        const SizedBox(width: 4),
                      ],
                      ?widget.trailing,
                    ],
                  ),
                ),
              ),
              if (error != null)
                FieldErrorLine(error, color: widget.errorColor),
            ],
          ),
        );
      },
    );
  }
}

/// What went wrong, below a field or a whole form.
class FieldErrorLine extends StatelessWidget {
  const FieldErrorLine(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final color = this.color ?? alertColor(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 20, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                text,
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  fontSize: 16,
                  height: 21 / 16,
                  color: color,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
