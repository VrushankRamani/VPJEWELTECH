import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/core_providers.dart';
import '../../../core/sync/sync_models.dart';
import '../../../core/sync/sync_providers.dart';
import '../application/auth_controller.dart';

/// Phase 7 Cloud Account, Sync Status, Failed Events & Conflict Review card.
class CloudSyncSettingsCard extends ConsumerStatefulWidget {
  const CloudSyncSettingsCard({super.key});

  @override
  ConsumerState<CloudSyncSettingsCard> createState() =>
      _CloudSyncSettingsCardState();
}

class _CloudSyncSettingsCardState extends ConsumerState<CloudSyncSettingsCard> {
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  bool _registerMode = false;
  bool _syncing = false;
  String? _syncMessage;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _syncNow() async {
    final active = await ref.read(activeBusinessProvider.future);
    if (active == null) return;
    setState(() {
      _syncing = true;
      _syncMessage = null;
    });
    try {
      final res = await ref
          .read(syncEngineProvider)
          .syncNow(businessId: active.business.id);
      ref.invalidate(syncStatusSnapshotProvider);
      ref.invalidate(openSyncConflictsProvider);
      ref.invalidate(failedOutboxEventsProvider);
      ref.invalidate(pendingOutboxCountProvider);
      if (mounted) setState(() => _syncMessage = res.message);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _reviewConflictDialog(
    BuildContext context,
    SyncConflictRecord c,
  ) async {
    final noteCtrl = TextEditingController();
    var choice = c.isImmutableEntity ? 'resolved_manual' : 'resolved_local';
    String? err;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Review Conflict: ${c.entityType}'),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    c.conflictReason,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  if (c.isImmutableEntity)
                    const Text(
                      'IMMUTABLE RECORD: Destructive overwrite is disabled. Correct via reversal/replacement and mark resolved manually.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.dangerColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  const SizedBox(height: 8),
                  const Text(
                    'Local Snapshot:',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  SelectableText(
                    c.localPayloadJson,
                    style: const TextStyle(fontSize: 11),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Cloud Snapshot:',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  SelectableText(
                    c.remotePayloadJson,
                    style: const TextStyle(fontSize: 11),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: choice,
                    decoration: const InputDecoration(labelText: 'Resolution'),
                    items: [
                      if (!c.isImmutableEntity) ...const [
                        DropdownMenuItem(
                          value: 'resolved_local',
                          child: Text('Keep Local Version'),
                        ),
                        DropdownMenuItem(
                          value: 'resolved_remote',
                          child: Text('Accept Cloud Version'),
                        ),
                      ],
                      const DropdownMenuItem(
                        value: 'resolved_manual',
                        child: Text(
                          'Handled Manually (Reversal / Replacement)',
                        ),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialogState(() => choice = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Resolution Note *',
                    ),
                  ),
                  if (err != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      err!,
                      style: const TextStyle(color: AppTheme.dangerColor),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Leave Open'),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  final active = await ref.read(activeBusinessProvider.future);
                  if (active == null) return;
                  await ref
                      .read(syncEngineProvider)
                      .resolveConflict(
                        businessId: active.business.id,
                        conflictId: c.id,
                        resolution: choice,
                        note: noteCtrl.text,
                        resolvedByProfileId: active.profile.id,
                      );
                  ref.invalidate(openSyncConflictsProvider);
                  ref.invalidate(syncStatusSnapshotProvider);
                  if (dialogContext.mounted) Navigator.of(dialogContext).pop();
                } catch (e) {
                  setDialogState(() => err = '$e');
                }
              },
              child: const Text('Save Resolution'),
            ),
          ],
        ),
      ),
    );
    noteCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(cloudAuthControllerProvider);
    final snapAsync = ref.watch(syncStatusSnapshotProvider);
    final conflictsAsync = ref.watch(openSyncConflictsProvider);
    final failedAsync = ref.watch(failedOutboxEventsProvider);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Cloud Account & Synchronization (Supabase)',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Chip(
                  label: Text(
                    auth.isSignedIn
                        ? 'Cloud Signed In'
                        : auth.mode == CloudAuthMode.localOnly
                        ? 'Local-Only Mode'
                        : 'Signed Out',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
              ],
            ),
            if (auth.message != null) ...[
              const SizedBox(height: 6),
              Text(
                auth.message!,
                style: TextStyle(
                  fontSize: 12.5,
                  color: auth.mode == CloudAuthMode.error
                      ? AppTheme.dangerColor
                      : AppTheme.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: 12),

            if (auth.mode == CloudAuthMode.signedOut) ...[
              if (_registerMode) ...[
                TextField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(labelText: 'Full Name'),
                ),
                const SizedBox(height: 8),
              ],
              TextField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _passwordCtrl,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Password'),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: auth.busy
                        ? null
                        : () {
                            final ctrl = ref.read(
                              cloudAuthControllerProvider.notifier,
                            );
                            if (_registerMode) {
                              ctrl.register(
                                _nameCtrl.text,
                                _emailCtrl.text,
                                _passwordCtrl.text,
                              );
                            } else {
                              ctrl.signIn(_emailCtrl.text, _passwordCtrl.text);
                            }
                          },
                    child: Text(_registerMode ? 'Register' : 'Sign In'),
                  ),
                  TextButton(
                    onPressed: () =>
                        setState(() => _registerMode = !_registerMode),
                    child: Text(
                      _registerMode
                          ? 'Have an account? Sign In'
                          : 'Create Account',
                    ),
                  ),
                  TextButton(
                    onPressed: auth.busy
                        ? null
                        : () => ref
                              .read(cloudAuthControllerProvider.notifier)
                              .resetPassword(_emailCtrl.text),
                    child: const Text('Reset Password'),
                  ),
                ],
              ),
            ] else if (auth.isSignedIn) ...[
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Account: ${auth.email ?? auth.userId}'),
                  OutlinedButton.icon(
                    onPressed: auth.busy
                        ? null
                        : () => ref
                              .read(cloudAuthControllerProvider.notifier)
                              .signOut(),
                    icon: const Icon(Icons.logout, size: 16),
                    label: const Text('Sign Out (Keep Local Data)'),
                  ),
                ],
              ),
            ],

            const Divider(height: 24),
            snapAsync.when(
              loading: () => const LinearProgressIndicator(),
              error: (e, _) => Text('Sync status unavailable: $e'),
              data: (snap) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    children: [
                      Text('Pending Uploads: ${snap.pendingCount}'),
                      Text('Failed: ${snap.failedCount}'),
                      Text('Conflicts: ${snap.conflictCount}'),
                      Text(
                        'Last Sync: ${snap.lastSuccessfulSyncAt?.substring(0, 19).replaceFirst('T', ' ') ?? 'Never'}',
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _syncing ? null : _syncNow,
                    icon: const Icon(Icons.sync, size: 18),
                    label: Text(_syncing ? 'Syncing...' : 'Sync Now'),
                  ),
                  if (_syncMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(_syncMessage!, style: const TextStyle(fontSize: 12.5)),
                  ],
                ],
              ),
            ),

            failedAsync.when(
              loading: () => const SizedBox.shrink(),
              error: (_, _) => const SizedBox.shrink(),
              data: (failed) {
                if (failed.isEmpty) return const SizedBox.shrink();
                return ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    'Failed Sync Events (${failed.length})',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.dangerColor,
                    ),
                  ),
                  children: [
                    for (final ev in failed)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          '${ev.entityType} • ${ev.operation} (${ev.errorKind?.dbValue ?? ev.status})',
                        ),
                        subtitle: Text(ev.lastError ?? 'No details'),
                        trailing: ev.status == 'failed'
                            ? OutlinedButton(
                                onPressed: () async {
                                  await ref
                                      .read(syncEngineProvider)
                                      .retryFailedEvent(ev.id);
                                  ref.invalidate(failedOutboxEventsProvider);
                                  ref.invalidate(syncStatusSnapshotProvider);
                                },
                                child: const Text('Retry'),
                              )
                            : null,
                      ),
                  ],
                );
              },
            ),

            conflictsAsync.when(
              loading: () => const SizedBox.shrink(),
              error: (_, _) => const SizedBox.shrink(),
              data: (conflicts) {
                if (conflicts.isEmpty) return const SizedBox.shrink();
                return ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    'Open Conflicts Requiring Review (${conflicts.length})',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.warningColor,
                    ),
                  ),
                  children: [
                    for (final c in conflicts)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          '${c.entityType} • ${c.isImmutableEntity ? 'IMMUTABLE' : 'Mutable'}',
                        ),
                        subtitle: Text(c.conflictReason),
                        trailing: FilledButton(
                          onPressed: () => _reviewConflictDialog(context, c),
                          child: const Text('Review'),
                        ),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
            const Text(
              'Note: Cloud sync is NOT a guaranteed backup. Always keep verified local SQLite backups.',
              style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
            ),
          ],
        ),
      ),
    );
  }
}
