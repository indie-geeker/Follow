import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:follow/core/theme/app_theme.dart';
import 'package:follow/data/models/user.dart';
import 'package:follow/shared/widgets/user_avatar.dart';

void main() {
  testWidgets('UserAvatar guards empty and whitespace-only usernames', (
    tester,
  ) async {
    for (final username in ['', '   ']) {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: UserAvatar(
              user: User(
                id: 'u1',
                username: username,
                email: 'empty@example.com',
                role: 'User',
              ),
            ),
          ),
        ),
      );
      expect(find.text('?'), findsOneWidget);
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: const Scaffold(
          body: UserAvatar(
            user: User(
              id: 'u2',
              username: '  alice',
              email: 'alice@example.com',
              role: 'User',
            ),
          ),
        ),
      ),
    );
    expect(find.text('A'), findsOneWidget);
  });
}
