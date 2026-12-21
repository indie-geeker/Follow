import 'package:flutter/material.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/data/models/user.dart';
import 'package:follow/shared/widgets/loading/app_content_skeleton.dart';
import 'package:follow/shared/widgets/states/app_state_kind.dart';
import 'package:follow/shared/widgets/states/app_state_view.dart';

typedef LoadSessions = Future<List<SessionInfo>> Function();
typedef RevokeSession = Future<void> Function(SessionInfo session);

class SessionManagementSheet extends StatefulWidget {
  const SessionManagementSheet({
    required this.loadSessions,
    required this.onRevoke,
    required this.onLogoutAll,
    super.key,
  });

  final LoadSessions loadSessions;
  final RevokeSession onRevoke;
  final Future<void> Function() onLogoutAll;

  @override
  State<SessionManagementSheet> createState() => _SessionManagementSheetState();
}

class _SessionManagementSheetState extends State<SessionManagementSheet> {
  late Future<List<SessionInfo>> _sessions;
  String? _busySessionId;
  bool _loggingOutAll = false;

  @override
  void initState() {
    super.initState();
    _sessions = widget.loadSessions();
  }

  void _reload() {
    final nextSessions = widget.loadSessions();
    setState(() {
      _sessions = nextSessions;
    });
  }

  Future<void> _revoke(SessionInfo session) async {
    if (_busySessionId != null || _loggingOutAll) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _busySessionId = session.id);
    try {
      await widget.onRevoke(session);
      if (!mounted) return;
      if (!session.isCurrent) _reload();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.get('revokeDeviceFailed'))),
      );
    } finally {
      if (mounted) setState(() => _busySessionId = null);
    }
  }

  Future<void> _logoutAll() async {
    if (_busySessionId != null || _loggingOutAll) return;
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.get('logoutAllDevices')),
        content: Text(l10n.get('logoutAllConfirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.get('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(dialogContext).colorScheme.error,
            ),
            child: Text(l10n.get('logoutAllDevices')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _loggingOutAll = true);
    try {
      await widget.onLogoutAll();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.get('logoutAllFailed'))),
      );
    } finally {
      if (mounted) setState(() => _loggingOutAll = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                l10n.get('loginDevices'),
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.get('sessionsSubtitle'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Flexible(
                child: FutureBuilder<List<SessionInfo>>(
                  future: _sessions,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const AppContentSkeleton(
                        itemCount: 3,
                        itemHeight: 64,
                      );
                    }
                    if (snapshot.hasError) {
                      return AppStateView(
                        kind: AppStateKind.offline,
                        title: l10n.get('cannotConnectDeviceService'),
                        description: l10n.get('checkNetworkRetry'),
                        actionLabel: l10n.get('retry'),
                        onAction: _reload,
                        illustrationSize: 112,
                        padding: EdgeInsets.zero,
                      );
                    }
                    final sessions = snapshot.data ?? const <SessionInfo>[];
                    if (sessions.isEmpty) {
                      return AppStateView(
                        kind: AppStateKind.emptyLibrary,
                        title: l10n.get('noActiveDevices'),
                        description: l10n.get('noActiveDevicesDesc'),
                        illustrationSize: 112,
                        padding: EdgeInsets.zero,
                      );
                    }
                    return ListView.separated(
                      shrinkWrap: true,
                      itemCount: sessions.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final session = sessions[index];
                        final busy = _busySessionId == session.id;
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            session.isCurrent
                                ? Icons.smartphone_rounded
                                : Icons.devices_rounded,
                          ),
                          title: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  session.deviceName?.trim().isNotEmpty == true
                                      ? session.deviceName!.trim()
                                      : session.clientType,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (session.isCurrent) ...[
                                const SizedBox(width: 8),
                                Chip(
                                  label: Text(l10n.get('currentDevice')),
                                  visualDensity: VisualDensity.compact,
                                ),
                              ],
                            ],
                          ),
                          subtitle: Text(() {
                            final ip = session.ipAddress?.trim();
                            final lastUsed = l10n.format('lastUsedAt', {
                              'time': _formatTime(session.lastUsedAt),
                            });
                            return ip != null && ip.isNotEmpty
                                ? '$ip · $lastUsed'
                                : lastUsed;
                          }()),
                          trailing: IconButton(
                            key: ValueKey('revoke-${session.id}'),
                            tooltip: session.isCurrent
                                ? l10n.get('logoutThisDevice')
                                : l10n.get('revokeDevice'),
                            onPressed: busy ? null : () => _revoke(session),
                            icon: busy
                                ? const SizedBox.square(
                                    dimension: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.logout_rounded),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const ValueKey('logout-all-sessions'),
                onPressed: _loggingOutAll ? null : _logoutAll,
                icon: _loggingOutAll
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.phonelink_erase_rounded),
                label: Text(l10n.get('logoutAllDevices')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatTime(DateTime value) {
    final local = value.toLocal();
    String twoDigits(int value) => value.toString().padLeft(2, '0');
    return '${local.year}-${twoDigits(local.month)}-${twoDigits(local.day)} '
        '${twoDigits(local.hour)}:${twoDigits(local.minute)}';
  }
}
