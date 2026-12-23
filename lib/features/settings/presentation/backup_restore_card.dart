import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/services/backup_providers.dart';
import '../../../core/services/backup_service.dart';
import '../../../core/utils/formatters.dart';
import '../../business_setup/application/business_providers.dart';

/// Phase 8 Local Backup & Restore panel embedded in [SettingsScreen].
///
/// Always works 100% offline with cloud sync disabled (`BK-05`). Validates
/// SHA-256 checksums & `PRAGMA integrity_check;`, warns clearly before
/// replacing local data (`BK-04`), and creates an automatic pre-restore safety
/// backup before overwriting the live database.
class BackupRestoreCard extends ConsumerStatefulWidget {
  const BackupRestoreCard({super.key});

  @override
  ConsumerState<BackupRestoreCard> createState() => _BackupRestoreCardState();
}

class _BackupRestoreCardState extends ConsumerState<BackupRestoreCard> {
  bool _busy = false;
  String? _backupDirPath;
  List<File> _recentBackups = const [];

  @override
  void initState() {
    super.initState();
    _loadDirectoryInfo();
  }

  Future<void> _loadDirectoryInfo() async {
    try {
      final service = ref.read(backupServiceProvider);
      final dir = await service.getDefaultBackupDirectory();
      final files = await service.listBackups(directory: dir);
      if (!mounted) return;
      setState(() {
        _backupDirPath = dir.path;
        _recentBackups = files.take(5).toList();
      });
    } catch (_) {
      // Path provider may be unavailable inside minimal widget tests.
    }
  }

  Future<void> _createAndExportBackup() async {
    setState(() => _busy = true);
    try {
      final db = ref.read(appDatabaseProvider);
      final service = ref.read(backupServiceProvider);
      final result = await service.createBackup(db);
      await _loadDirectoryInfo();

      final savedUri = await FilePicker.saveFile(
        fileName: result.filePath.split(Platform.pathSeparator).last,
        bytes: result.bytes,
        mimeType: 'application/json',
        dialogTitle: 'Export Local Backup (.ssbak)',
      );

      if (!mounted) return;
      final dest = savedUri != null ? savedUri.toString() : result.filePath;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Backup created (schema v${result.manifest.schemaVersion}, SHA-256 verified): $dest',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Backup failed: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickAndRestoreBackup() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: 'Select Backup File (.ssbak)',
      type: FileType.custom,
      allowedExtensions: const [BackupService.backupExtension, 'json'],
    );
    if (picked == null) return;

    setState(() => _busy = true);
    try {
      final bytes = picked.path != null
          ? await File(picked.path!).readAsBytes()
          : await picked.readAsBytes();

      final service = ref.read(backupServiceProvider);
      final validated = await service.validateBackupBytes(bytes);

      if (!mounted) return;
      final currentDeviceCode =
          ref.read(deviceSeriesCodeProvider).value ?? 'D1';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => _RestoreConfirmDialog(
          manifest: validated.manifest,
          currentDeviceSeriesCode: currentDeviceCode,
        ),
      );
      if (confirmed != true || !mounted) return;

      final db = ref.read(appDatabaseProvider);
      final restored = await service.restoreBackup(
        currentDatabase: db,
        containerBytes: bytes,
      );

      ref.read(databaseReplacerProvider)(restored.restoredDatabase);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Backup restored safely. Pre-restore safety backup saved to: ${restored.safetyBackupPath}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Restore rejected: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _updateAutoConfig(AutoBackupConfig next) async {
    final db = ref.read(appDatabaseProvider);
    await ref.read(backupServiceProvider).saveAutoBackupConfig(db, next);
    ref.invalidate(autoBackupConfigProvider);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final autoConfig =
        ref.watch(autoBackupConfigProvider).value ?? const AutoBackupConfig();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.backup_outlined, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Local Backup & Restore (Offline-Safe)',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Cloud sync is NOT a guaranteed backup (Supabase free-tier projects can pause after inactivity). '
              'Export periodic .ssbak backups locally to protect your accounting and stock records.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (_backupDirPath != null) ...[
              const SizedBox(height: 6),
              SelectableText(
                'Default Backup Folder: $_backupDirPath',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : _createAndExportBackup,
                  icon: const Icon(Icons.save_alt, size: 18),
                  label: const Text('Backup & Export'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _pickAndRestoreBackup,
                  icon: const Icon(Icons.restore, size: 18),
                  label: const Text('Restore Backup'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Automatic local backup on app start'),
              subtitle: Text(
                'Every ${autoConfig.intervalDays} day(s), keep newest ${autoConfig.retentionCount} auto backup(s)'
                '${autoConfig.lastBackupAt != null ? ' • Last: ${AppFormatters.formatIsoDateTime(autoConfig.lastBackupAt)}' : ''}',
              ),
              value: autoConfig.enabled,
              onChanged: (v) => _updateAutoConfig(
                AutoBackupConfig(
                  enabled: v,
                  intervalDays: autoConfig.intervalDays,
                  retentionCount: autoConfig.retentionCount,
                  lastBackupAt: autoConfig.lastBackupAt,
                ),
              ),
            ),
            if (_recentBackups.isNotEmpty) ...[
              const Divider(),
              const SizedBox(height: 6),
              Text(
                'Recent Local Backups',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              for (final file in _recentBackups)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    file.path.split(Platform.pathSeparator).last,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _RestoreConfirmDialog extends StatelessWidget {
  const _RestoreConfirmDialog({
    required this.manifest,
    required this.currentDeviceSeriesCode,
  });

  final BackupManifest manifest;
  final String currentDeviceSeriesCode;

  @override
  Widget build(BuildContext context) {
    final seriesMismatch = manifest.deviceSeriesCode != currentDeviceSeriesCode;
    return AlertDialog(
      title: const Text('Replace Local Data with Backup?'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Restoring will REPLACE your current local SQLite database. '
              'A pre-restore safety backup will be created automatically first.',
            ),
            const SizedBox(height: 12),
            Text(
              'Backup date: ${AppFormatters.formatIsoDateTime(manifest.createdAt)}',
            ),
            Text('Schema version: v${manifest.schemaVersion}'),
            Text('Businesses: ${manifest.businessCount}'),
            Text('Source device series: ${manifest.deviceSeriesCode}'),
            Text(
              'Checksum verified: ${manifest.sha256Hex.substring(0, 16)}...',
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.warning.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                seriesMismatch
                    ? 'Warning: Backup device series (${manifest.deviceSeriesCode}) differs from this device ($currentDeviceSeriesCode). '
                          'After restoring, verify Settings -> Device Series Code so two devices never share offline invoice prefixes.'
                    : 'Note: If restoring onto a second device, change Settings -> Device Series Code immediately to prevent invoice number collisions.',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Restore Now'),
        ),
      ],
    );
  }
}
