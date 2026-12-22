import 'package:flutter/material.dart';
import 'package:follow/data/services/auth/auth_repository.dart';

typedef DeleteAccount = Future<void> Function(String password);

class DeleteAccountDialog extends StatefulWidget {
  const DeleteAccountDialog({required this.onDelete, super.key});

  final DeleteAccount onDelete;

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
      setState(() => _error = _messageFor(error.failure));
    } on Object {
      if (!mounted) return;
      setState(() => _error = _messageFor(AccountDeletionFailure.unknown));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  String _messageFor(AccountDeletionFailure failure) {
    return switch (failure) {
      AccountDeletionFailure.invalidPassword => '当前密码不正确，请重新输入。',
      AccountDeletionFailure.lastAdministrator =>
        '这是服务器最后一个管理员账号。请先转移管理员权限；若不再使用该实例，请由服务器所有者关闭服务器。',
      AccountDeletionFailure.sessionExpired =>
        '登录已失效，服务器未确认删除账号。本机会话已退出，离线内容清理会在应用启动时继续。请重新登录后再删除账号。',
      AccountDeletionFailure.serverUnavailable => '服务器未确认删除，本地账号和下载内容均已保留。',
      AccountDeletionFailure.unknown => '删除未完成，本地账号和下载内容均已保留。',
    };
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('删除账号'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('删除后，服务器账号、登录会话以及本设备上的离线音乐都将被永久清除。'),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('delete-account-password'),
              controller: _passwordController,
              obscureText: true,
              enabled: !_submitting,
              autofillHints: const [AutofillHints.password],
              decoration: const InputDecoration(
                labelText: '当前密码',
                border: OutlineInputBorder(),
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
              title: const Text('我确认永久删除账号及本机离线内容'),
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
          child: const Text('取消'),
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
              : const Text('永久删除'),
        ),
      ],
    );
  }
}
