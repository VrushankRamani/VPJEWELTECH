import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/sync/sync_providers.dart';
import '../../../core/sync/sync_transport.dart';
import '../../../core/utils/formatters.dart';
import '../../business_setup/application/business_providers.dart';

/// Conflict Review & Explicit Resolution screen (`/settings/sync-conflicts`).
///
/// Displays diverging local vs server payloads without ever silently
/// overwriting either side (`OFF-07`). Resolving requires explicit notes
/// persisted to `audit_logs`.
class SyncConflictsScreen extends ConsumerWidget {
  const SyncConflictsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final conflictsAsync = ref.watch(syncConflictsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Sync Conflict Review')),
      body: conflictsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Failed to load conflicts: $e')),
        data: (conflicts) {
          if (conflicts.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.verified_outlined,
                      size: 48,
                      color: scheme.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'No sync conflicts recorded',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'When local pending edits diverge from the cloud server, both versions are preserved here for review.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          return ListView.separated(
            padding: const EdgeInsets.all(20),
            itemCount: conflicts.length,
            separatorBuilder: (_, _) => const SizedBox(height: 14),
            itemBuilder: (context, index) =>
                _ConflictCard(conflict: conflicts[index]),
          );
        },
      ),
    );
  }
}

class _ConflictCard extends ConsumerWidget {
  const _ConflictCard({required this.conflict});

  final SyncConflictRecord conflict;

  String _prettyJson(String raw) {
    try {
      const encoder = JsonEncoder.withIndent('  ');
      return encoder.convert(jsonDecode(raw));
    } catch (_) {
      return raw;
    }
  }

  Future<void> _resolve(
    BuildContext context,
    WidgetRef ref,
    String resolution,
  ) async {
    final notes = await showDialog<String>(
      context: context,
      builder: (_) => _ResolveConflictDialog(resolution: resolution),
    );
    if (notes == null || notes.trim().isEmpty) return;

    final businessId = await ref.read(activeBusinessIdProvider.future);
    if (businessId == null) return;
    final owner = await ref.read(localOwnerProfileProvider.future);

    try {
      await ref
          .read(syncEngineProvider)
          .resolveConflict(
            businessId: businessId,
            conflictId: conflict.id,
            resolution: resolution,
            notes: notes,
            actorProfileId: owner?.id,
          );
      ref.invalidate(syncConflictsProvider);
      ref.invalidate(syncHealthProvider);
      ref.invalidate(auditLogCountProvider);

      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            resolution == 'local'
                ? 'Kept local version and queued update for sync (audited).'
                : 'Accepted server version and recorded audit log.',
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Resolution failed: $e')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final badgeColor = conflict.isOpen ? AppTheme.danger : AppTheme.success;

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
                    '${conflict.entityType} • ${conflict.entityId}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    conflict.status.toUpperCase(),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: badgeColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Reason: ${conflict.conflictReason}  •  '
              'Detected: ${AppFormatters.formatIsoDateTime(conflict.createdAt)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final localBox = _PayloadBox(
                  title: 'Local Payload (Device)',
                  jsonText: _prettyJson(conflict.localPayloadJson),
                  tint: scheme.primaryContainer.withValues(alpha: 0.35),
                );
                final serverBox = _PayloadBox(
                  title: 'Server Payload (Cloud)',
                  jsonText: _prettyJson(conflict.serverPayloadJson),
                  tint: AppTheme.warning.withValues(alpha: 0.12),
                );
                if (constraints.maxWidth >= 680) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: localBox),
                      const SizedBox(width: 12),
                      Expanded(child: serverBox),
                    ],
                  );
                }
                return Column(
                  children: [localBox, const SizedBox(height: 10), serverBox],
                );
              },
            ),
            const SizedBox(height: 14),
            if (conflict.isOpen)
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: () => _resolve(context, ref, 'local'),
                    icon: const Icon(Icons.smartphone_outlined, size: 18),
                    label: const Text('Keep Local'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _resolve(context, ref, 'server'),
                    icon: const Icon(Icons.cloud_download_outlined, size: 18),
                    label: const Text('Accept Server'),
                  ),
                ],
              )
            else
              Text(
                'Resolved ${AppFormatters.formatIsoDateTime(conflict.resolvedAt)} — '
                'Notes: ${conflict.resolutionNotes ?? '-'}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PayloadBox extends StatelessWidget {
  const _PayloadBox({
    required this.title,
    required this.jsonText,
    required this.tint,
  });

  final String title;
  final String jsonText;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          SelectableText(
            jsonText,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
          ),
        ],
      ),
    );
  }
}

class _ResolveConflictDialog extends StatefulWidget {
  const _ResolveConflictDialog({required this.resolution});

  final String resolution;

  @override
  State<_ResolveConflictDialog> createState() => _ResolveConflictDialogState();
}

class _ResolveConflictDialogState extends State<_ResolveConflictDialog> {
  final _notesCtrl = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  @override
  void dispose() {
    _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isLocal = widget.resolution == 'local';
    return AlertDialog(
      title: Text(isLocal ? 'Keep Local Version?' : 'Accept Server Version?'),
      content: Form(
        key: _formKey,
        child: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isLocal
                    ? 'Local values will be kept, bumped in version, and queued for re-sync.'
                    : 'Server values will replace the local row and resolve pending outbox items.',
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _notesCtrl,
                decoration: const InputDecoration(
                  labelText: 'Resolution Notes (required for audit log) *',
                ),
                maxLines: 2,
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? 'Please enter a reason for this resolution.'
                    : null,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            Navigator.of(context).pop(_notesCtrl.text.trim());
          },
          child: const Text('Confirm'),
        ),
      ],
    );
  }
}
