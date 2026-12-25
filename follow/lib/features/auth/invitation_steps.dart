import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/features/auth/invitation_rack.dart';
import 'package:follow/shared/widgets/orbit/form_page.dart';
import 'package:follow/shared/widgets/orbit/pill_buttons.dart';
import 'package:follow/shared/widgets/orbit/shaking.dart';
import 'package:follow/shared/widgets/orbit/tab_field.dart';

/// First step of joining on phones: the link from the administrator.
class InvitationLinkStep extends StatelessWidget {
  const InvitationLinkStep({
    super.key,
    required this.controller,
    required this.error,
    required this.mistakes,
    required this.busy,
    required this.onChanged,
    required this.onVerify,
    required this.onScan,
  });

  final TextEditingController controller;
  final String? error;

  /// How often something went wrong so far.
  final int mistakes;
  final bool busy;
  final VoidCallback onChanged;
  final VoidCallback onVerify;

  /// Null where there is no camera to scan with.
  final VoidCallback? onScan;

  Future<void> _paste(BuildContext context) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    // iPhones ask before an app may read what was copied elsewhere.
    final refused = data == null && await Clipboard.hasStrings();
    if (!context.mounted || busy) return;
    if (text.isEmpty) {
      SnackBarHelper.showInfo(
        context,
        AppLocalizations.of(
          context,
        ).get(refused ? 'pasteRefused' : 'nothingToPaste'),
      );
      return;
    }
    controller.text = text;
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return FormPage(
      title: l10n.get('joinWithInvitation'),
      hint: l10n.get('invitationStepIntro'),
      banner: const Padding(
        padding: EdgeInsets.only(top: 8),
        child: InvitationRack(middle: EmptySlot()),
      ),
      busy: busy,
      children: [
        ValueListenableBuilder(
          valueListenable: controller,
          builder: (context, value, _) {
            final empty = value.text.trim().isEmpty;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Shaking(
                  count: mistakes,
                  child: TabField(
                    key: const ValueKey('invitation-link-input'),
                    label: l10n.get('invitationLink'),
                    controller: controller,
                    hintText: 'https://…/invite#…',
                    error: error,
                    lines: 3,
                    readOnly: busy,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.done,
                    onChanged: (_) => onChanged(),
                    onSubmitted: (_) {
                      if (!busy && !empty) onVerify();
                    },
                    trailing: value.text.isEmpty
                        ? _PasteButton(
                            onPressed: busy ? null : () => _paste(context),
                          )
                        : Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: IconButton(
                              tooltip: l10n.get('clearLink'),
                              color: context.followTokens.textSecondary,
                              icon: const Icon(Icons.close_rounded),
                              onPressed: busy
                                  ? null
                                  : () {
                                      controller.clear();
                                      onChanged();
                                    },
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 8),
                MainPill(
                  key: const ValueKey('verify-invitation-button'),
                  label: l10n.get('verifyInvitation'),
                  busy: busy,
                  onPressed: empty ? null : onVerify,
                ),
              ],
            );
          },
        ),
        if (onScan != null) ...[
          const SizedBox(height: 12),
          OutlinedPill(
            label: l10n.get('scanQrCode'),
            icon: Icons.qr_code_2_rounded,
            onPressed: busy ? null : onScan,
          ),
        ],
      ],
    );
  }
}

class _PasteButton extends StatelessWidget {
  const _PasteButton({required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: TextButton.icon(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 12),
        ),
        foregroundColor: WidgetStatePropertyAll(
          context.followTokens.textPrimary,
        ),
        textStyle: WidgetStatePropertyAll(
          Theme.of(context).textTheme.titleMedium?.copyWith(
            fontSize: 17,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      icon: const Icon(Icons.content_paste_rounded, size: 22),
      label: Text(AppLocalizations.of(context).get('paste')),
      onPressed: onPressed,
    ),
  );
}

/// Second step of joining on phones: the account on the verified server.
class InvitationAccountStep extends StatelessWidget {
  const InvitationAccountStep({
    super.key,
    required this.formKey,
    required this.serverName,
    required this.serverDetails,
    required this.username,
    required this.email,
    required this.password,
    required this.checkUsername,
    required this.checkEmail,
    required this.checkPassword,
    required this.emailFixed,
    required this.obscurePassword,
    required this.onToggleObscured,
    required this.error,
    required this.mistakes,
    required this.busy,
    required this.onChanged,
    required this.onBack,
    required this.onJoin,
  });

  final GlobalKey<FormState> formKey;
  final String serverName;

  /// Address and role.
  final String serverDetails;
  final TextEditingController username;
  final TextEditingController email;
  final TextEditingController password;
  final FormFieldValidator<String> checkUsername;
  final FormFieldValidator<String> checkEmail;
  final FormFieldValidator<String> checkPassword;

  /// Whether the invitation is only for this email.
  final bool emailFixed;
  final bool obscurePassword;
  final VoidCallback onToggleObscured;
  final String? error;
  final int mistakes;
  final bool busy;
  final VoidCallback onChanged;
  final VoidCallback onBack;
  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    return FormPage(
      title: l10n.get('createYourAccount'),
      banner: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: InvitationRack(middle: ServerSleeve(name: serverName)),
      ),
      busy: busy,
      onBack: onBack,
      children: [
        Semantics(
          container: true,
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                serverName,
                key: const ValueKey('verified-instance-name'),
                style: textTheme.titleLarge?.copyWith(
                  fontSize: 24,
                  height: 30 / 24,
                  fontWeight: FontWeight.w500,
                  color: tokens.textPrimary,
                ),
              ),
              Text(
                serverDetails,
                style: textTheme.bodyLarge?.copyWith(
                  fontSize: 16,
                  height: 22 / 16,
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Shaking(
          count: mistakes,
          child: AutofillGroup(
            child: Form(
              key: formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TabField(
                    key: const ValueKey('invitation-username'),
                    label: l10n.get('username'),
                    controller: username,
                    readOnly: busy,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.newUsername],
                    onChanged: (_) => onChanged(),
                    validator: checkUsername,
                  ),
                  TabField(
                    key: const ValueKey('invitation-email'),
                    label: l10n.get('email'),
                    controller: email,
                    readOnly: busy || emailFixed,
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.next,
                    autofillHints: emailFixed
                        ? null
                        : const [AutofillHints.email],
                    onChanged: (_) => onChanged(),
                    validator: checkEmail,
                    trailing: emailFixed
                        ? Padding(
                            padding: const EdgeInsets.only(right: 16),
                            child: Icon(
                              Icons.lock_outline_rounded,
                              size: 22,
                              color: tokens.textSecondary,
                              semanticLabel: l10n.get('emailSetByAdmin'),
                            ),
                          )
                        : null,
                  ),
                  TabField(
                    key: const ValueKey('invitation-password'),
                    label: l10n.get('password'),
                    controller: password,
                    hintText: l10n.get('passwordRuleHint'),
                    readOnly: busy,
                    obscured: obscurePassword,
                    onToggleObscured: onToggleObscured,
                    textInputAction: TextInputAction.done,
                    autofillHints: const [AutofillHints.newPassword],
                    onChanged: (_) => onChanged(),
                    onSubmitted: (_) {
                      if (!busy) onJoin();
                    },
                    validator: checkPassword,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (error case final error?)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Transform.translate(
              offset: const Offset(0, -8),
              child: FieldErrorLine(error),
            ),
          ),
        const SizedBox(height: 8),
        MainPill(
          key: const ValueKey('accept-invitation-button'),
          label: l10n.get('joinServer'),
          busy: busy,
          onPressed: onJoin,
        ),
      ],
    );
  }
}
