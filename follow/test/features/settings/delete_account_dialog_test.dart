import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/services/auth/auth_repository.dart';
import 'package:follow/features/settings/delete_account_dialog.dart';

void main() {
  testWidgets(
    'DeleteAccountDialog requires password and explicit confirmation before submitting',
    (tester) async {
      String? submittedPassword;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeleteAccountDialog(
              onDelete: (password) async {
                submittedPassword = password;
              },
            ),
          ),
        ),
      );

      final submitFinder = find.byKey(const ValueKey('delete-account-submit'));
      expect(tester.widget<FilledButton>(submitFinder).onPressed, isNull);

      await tester.enterText(
        find.byKey(const ValueKey('delete-account-password')),
        'StrongPassword!2026',
      );
      await tester.pump();
      expect(tester.widget<FilledButton>(submitFinder).onPressed, isNull);

      await tester.tap(
        find.byKey(const ValueKey('delete-account-confirmation')),
      );
      await tester.pump();
      expect(tester.widget<FilledButton>(submitFinder).onPressed, isNotNull);

      await tester.tap(submitFinder);
      await tester.pumpAndSettle();

      expect(submittedPassword, 'StrongPassword!2026');
    },
  );

  testWidgets('DeleteAccountDialog displays mapped server error on failure', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeleteAccountDialog(
            onDelete: (_) async {
              throw const AccountDeletionException(
                AccountDeletionFailure.lastAdministrator,
              );
            },
          ),
        ),
      ),
    );

    await tester.enterText(
      find.byKey(const ValueKey('delete-account-password')),
      'StrongPassword!2026',
    );
    await tester.tap(find.byKey(const ValueKey('delete-account-confirmation')));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('delete-account-submit')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('delete-account-error')),
      findsOneWidget,
    );
    expect(find.textContaining('最后一个管理员'), findsOneWidget);
  });
}
