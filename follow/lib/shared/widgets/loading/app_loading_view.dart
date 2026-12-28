import 'package:flutter/material.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/shared/widgets/orbit/spinning.dart';

/// A turning record in the middle of a page or panel that is still loading.
class AppLoadingView extends StatelessWidget {
  const AppLoadingView({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Semantics(
          label: AppLocalizations.of(context).get('loadingShort'),
          child: RecordSpinner(
            size: 56,
            disc: tokens.plank,
            lines: tokens.brandPrimary,
          ),
        ),
      ),
    );
  }
}
