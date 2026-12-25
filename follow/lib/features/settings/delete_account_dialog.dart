import 'package:flutter/material.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/data/services/auth/auth_repository.dart';
import 'package:follow/shared/widgets/orbit/form_page.dart';
import 'package:follow/shared/widgets/orbit/pill_buttons.dart';
import 'package:follow/shared/widgets/orbit/tab_field.dart';

typedef DeleteAccount = Future<void> Function(String password);

class DeleteAccountDialog extends StatefulWidget {
  const DeleteAccountDialog({
    required this.onDelete,
    this.asPage = false,
    super.key,
  });

  final DeleteAccount onDelete;

  /// Fills the screen, as on phones, instead of being a dialog.
  final bool asPage;

  @override
  State<DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<DeleteAccountDialog> {
  final _passwordController = TextEditingController();
  bool _confirmed = false;
  bool _submitting = false;
  String? _error;

  bool get _canSubmit =>
      !_submitting && _confirmed && _passwordController.text.isNotEmpty;

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_canSubmit) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.onDelete(_passwordController.text);
      if (mounted) Navigator.of(context).pop(true);
    } on AccountDeletionException catch (error) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      setState(() => _error = _messageFor(l10n, error.failure));
    } on Object {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      setState(
        () => _error = _messageFor(l10n, AccountDeletionFailure.unknown),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  String _messageFor(AppLocalizations l10n, AccountDeletionFailure failure) {
    return switch (failure) {
      AccountDeletionFailure.invalidPassword => l10n.get(
        'deleteAccountInvalidPassword',
      ),
      AccountDeletionFailure.lastAdministrator => l10n.get(
        'deleteAccountLastAdmin',
      ),
      AccountDeletionFailure.sessionExpired => l10n.get(
        'deleteAccountSessionExpired',
      ),
      AccountDeletionFailure.serverUnavailable => l10n.get(
        'deleteAccountServerUnavailable',
      ),
      AccountDeletionFailure.unknown => l10n.get('deleteAccountUnknownError'),
    };
  }

  Widget _buildPage(AppLocalizations l10n) => FormPage(
    title: l10n.get('deleteAccountTitle'),
    hint: l10n.get('deleteAccountWarning'),
    busy: _submitting,
    children: [
      TabField(
        label: l10n.get('currentPassword'),
        controller: _passwordController,
        readOnly: _submitting,
        obscured: true,
        textInputAction: TextInputAction.done,
        autofillHints: const [AutofillHints.password],
        error: _error,
        onChanged: (_) => setState(() => _error = null),
        onSubmitted: (_) => _submit(),
      ),
      CheckLine(
        text: l10n.get('deleteAccountConfirmCheckbox'),
        checked: _confirmed,
        onChanged: _submitting
            ? null
            : (value) => setState(() => _confirmed = value),
      ),
      const SizedBox(height: 14),
      MainPill(
        label: l10n.get('deleteAccountPermanentAction'),
        busy: _submitting,
        onPressed: _canSubmit ? _submit : null,
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (widget.asPage) return _buildPage(l10n);
    return AlertDialog(
      title: Text(l10n.get('deleteAccountTitle')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.get('deleteAccountWarning')),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('delete-account-password'),
              controller: _passwordController,
              obscureText: true,
              enabled: !_submitting,
              autofillHints: const [AutofillHints.password],
              decoration: InputDecoration(
                labelText: l10n.get('currentPassword'),
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() => _error = null),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              key: const ValueKey('delete-account-confirmation'),
              contentPadding: EdgeInsets.zero,
              value: _confirmed,
              onChanged: _submitting
                  ? null
                  : (value) => setState(() => _confirmed = value ?? false),
              title: Text(l10n.get('deleteAccountConfirmCheckbox')),
              controlAffinity: ListTileControlAffinity.leading,
            ),
            if (_error case final error?) ...[
              const SizedBox(height: 8),
              Text(
                error,
                key: const ValueKey('delete-account-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting
              ? null
              : () => Navigator.of(context).pop(false),
          child: Text(l10n.get('cancel')),
        ),
        FilledButton(
          key: const ValueKey('delete-account-submit'),
          onPressed: _canSubmit ? _submit : null,
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
          child: _submitting
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.get('deleteAccountPermanentAction')),
        ),
      ],
    );
  }
}
