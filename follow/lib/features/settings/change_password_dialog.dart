import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/data/providers/api_provider.dart';
import 'package:follow/shared/widgets/orbit/form_page.dart';
import 'package:follow/shared/widgets/orbit/pill_buttons.dart';
import 'package:follow/shared/widgets/orbit/tab_field.dart';

/// Lets the user choose another password. True once the server accepted it.
Future<bool> showChangePassword(BuildContext context) async {
  final asPage = usesFormPages(context);
  Widget build(BuildContext _) => _ChangePassword(asPage: asPage);
  final changed = asPage
      ? await openFormPage<bool>(context, build)
      : await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: build,
        );
  return changed ?? false;
}

class _ChangePassword extends ConsumerStatefulWidget {
  const _ChangePassword({required this.asPage});

  final bool asPage;

  @override
  ConsumerState<_ChangePassword> createState() => _ChangePasswordState();
}

class _ChangePasswordState extends ConsumerState<_ChangePassword> {
  static const _maxLength = 128;

  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscureCurrent = true;
  bool _obscureNext = true;
  bool _busy = false;
  String? _error;

  bool get _hasWhitespace => RegExp(r'\s').hasMatch(_next.text);

  bool get _canSave =>
      !_busy &&
      _current.text.isNotEmpty &&
      _next.text.length >= 6 &&
      _next.text.length <= _maxLength &&
      !_hasWhitespace &&
      _confirm.text == _next.text;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _edited(String _) => setState(() => _error = null);

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(apiServiceProvider)
          .changePassword(_current.text, _next.text);
      if (mounted) Navigator.pop(context, true);
    } catch (failure) {
      if (!mounted) return;
      final data = failure is DioException ? failure.response?.data : null;
      setState(() {
        _error = data is Map && data['message'] is String
            ? data['message'] as String
            : AppLocalizations.of(context).get('networkErrorRetry');
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final error = _hasWhitespace
        ? l10n.get('passwordWhitespaceError')
        : _confirm.text.isNotEmpty && _confirm.text != _next.text
        ? l10n.get('passwordsDoNotMatch')
        : _error;
    return widget.asPage ? _page(l10n, error) : _dialog(l10n, error);
  }

  Widget _page(AppLocalizations l10n, String? error) => FormPage(
    title: l10n.get('changePassword'),
    hint: l10n.get('changePasswordHint'),
    busy: _busy,
    children: [
      TabField(
        label: l10n.get('currentPassword'),
        controller: _current,
        readOnly: _busy,
        obscured: _obscureCurrent,
        onToggleObscured: () =>
            setState(() => _obscureCurrent = !_obscureCurrent),
        textInputAction: TextInputAction.next,
        autofillHints: const [AutofillHints.password],
        onChanged: _edited,
      ),
      TabField(
        label: l10n.get('newPassword'),
        controller: _next,
        readOnly: _busy,
        obscured: _obscureNext,
        onToggleObscured: () => setState(() => _obscureNext = !_obscureNext),
        textInputAction: TextInputAction.next,
        autofillHints: const [AutofillHints.newPassword],
        maxLength: _maxLength,
        onChanged: _edited,
      ),
      TabField(
        label: l10n.get('confirmPassword'),
        controller: _confirm,
        readOnly: _busy,
        obscured: _obscureNext,
        textInputAction: TextInputAction.done,
        autofillHints: const [AutofillHints.newPassword],
        maxLength: _maxLength,
        error: error,
        onChanged: _edited,
        onSubmitted: (_) => _save(),
      ),
      const SizedBox(height: 10),
      MainPill(
        label: l10n.get('save'),
        busy: _busy,
        onPressed: _canSave ? _save : null,
      ),
    ],
  );

  Widget _dialog(AppLocalizations l10n, String? error) {
    Widget eye({required bool obscured, required VoidCallback onPressed}) =>
        IconButton(
          tooltip: l10n.get(obscured ? 'showPassword' : 'hidePassword'),
          icon: Icon(
            obscured
                ? Icons.visibility_outlined
                : Icons.visibility_off_outlined,
          ),
          onPressed: onPressed,
        );
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(l10n.get('changePassword')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.get('changePasswordHint')),
              TextField(
                controller: _current,
                obscureText: _obscureCurrent,
                enabled: !_busy,
                decoration: InputDecoration(
                  labelText: l10n.get('currentPassword'),
                  suffixIcon: eye(
                    obscured: _obscureCurrent,
                    onPressed: () =>
                        setState(() => _obscureCurrent = !_obscureCurrent),
                  ),
                ),
                onChanged: _edited,
              ),
              TextField(
                controller: _next,
                obscureText: _obscureNext,
                enabled: !_busy,
                maxLength: _maxLength,
                decoration: InputDecoration(
                  labelText: l10n.get('newPassword'),
                  suffixIcon: eye(
                    obscured: _obscureNext,
                    onPressed: () =>
                        setState(() => _obscureNext = !_obscureNext),
                  ),
                ),
                onChanged: _edited,
              ),
              TextField(
                controller: _confirm,
                obscureText: _obscureNext,
                enabled: !_busy,
                maxLength: _maxLength,
                decoration: InputDecoration(
                  labelText: l10n.get('confirmPassword'),
                  errorText: error,
                ),
                onChanged: _edited,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(l10n.get('cancel')),
          ),
          FilledButton(
            onPressed: _canSave ? _save : null,
            child: Text(l10n.get('save')),
          ),
        ],
      ),
    );
  }
}
