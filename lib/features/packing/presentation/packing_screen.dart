import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/core_providers.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../application/packing_providers.dart';
import '../domain/packing_models.dart';

/// Internal packing & readiness screen (NO courier, LR, or delivery tracking).
class PackingScreen extends ConsumerWidget {
  const PackingScreen({super.key});

  Future<void> _openPackDialog(
    BuildContext context,
    WidgetRef ref,
    PackableOutputSummary output,
  ) async {
    final qtyCtrl = TextEditingController(text: '${output.remainingQty}');
    final weightCtrl = TextEditingController(
      text: output.remainingWeight
          .formatGrams(trimTrailingZeros: true)
          .replaceAll(' g', ''),
    );
    final packetCtrl = TextEditingController(text: '1');
    final notesCtrl = TextEditingController();
    var status = PackingStatus.completed;
    final formKey = GlobalKey<FormState>();
    String? error;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: Text('Pack ${output.productName}'),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Form(
                  key: formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Batch: ${output.batchNumber}\n'
                        'Remaining unpacked: ${output.remainingQty} pcs • '
                        '${output.remainingWeight.formatGrams(trimTrailingZeros: true)}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (error != null) ...[
                        Text(
                          error!,
                          style: const TextStyle(color: AppTheme.dangerColor),
                        ),
                        const SizedBox(height: 8),
                      ],
                      TextFormField(
                        controller: qtyCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Packed Quantity (pcs)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: weightCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Packed Gross Weight (g)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: packetCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Packet Count (optional)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<PackingStatus>(
                        isExpanded: true,
                        initialValue: status,
                        decoration: const InputDecoration(
                          labelText: 'Packing Status',
                        ),
                        items: [
                          for (final s in PackingStatus.values)
                            DropdownMenuItem(value: s, child: Text(s.label)),
                        ],
                        onChanged: (v) {
                          if (v != null) setDialogState(() => status = v);
                        },
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: notesCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(labelText: 'Notes'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  if (!formKey.currentState!.validate()) return;
                  try {
                    final active = await ref.read(
                      activeBusinessProvider.future,
                    );
                    if (active == null) return;
                    final deviceId = await ref
                        .read(appSettingsRepositoryProvider)
                        .getValue(AppSettingsRepository.keyDeviceId);
                    await ref
                        .read(packingRepositoryProvider)
                        .createPackingRecord(
                          businessId: active.business.id,
                          input: CreatePackingInput(
                            productionOutputId: output.outputId,
                            packedQty: int.tryParse(qtyCtrl.text.trim()) ?? 0,
                            packedGrossWeightMg: weightCtrl.text.trim().isEmpty
                                ? 0
                                : WeightMg.parseGrams(
                                    weightCtrl.text,
                                  ).milligrams,
                            packetCount: packetCtrl.text.trim().isEmpty
                                ? null
                                : int.tryParse(packetCtrl.text.trim()),
                            status: status,
                            notes: notesCtrl.text,
                          ),
                          actorProfileId: active.profile.id,
                          deviceId: deviceId,
                        );
                    ref.invalidate(packableOutputsProvider);
                    ref.invalidate(packingRecordsProvider);
                    ref.invalidate(pendingOutboxCountProvider);
                    ref.invalidate(businessAuditLogsProvider);
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                  } catch (e) {
                    setDialogState(() => error = '$e');
                  }
                },
                child: const Text('Save Packing'),
              ),
            ],
          );
        },
      ),
    );
    qtyCtrl.dispose();
    weightCtrl.dispose();
    packetCtrl.dispose();
    notesCtrl.dispose();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final outputsAsync = ref.watch(packableOutputsProvider);
    final recordsAsync = ref.watch(packingRecordsProvider);

    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          const Material(
            color: Colors.white,
            child: TabBar(
              tabs: [
                Tab(text: 'Awaiting Packing'),
                Tab(text: 'Packing History'),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: TabBarView(
              children: [
                outputsAsync.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) =>
                      ErrorStateView(message: 'Failed to load outputs: $e'),
                  data: (outputs) {
                    if (outputs.isEmpty) {
                      return const Center(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'No completed manufacturing outputs waiting for packing yet.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppTheme.textSecondary),
                          ),
                        ),
                      );
                    }
                    return ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: outputs.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, i) {
                        final o = outputs[i];
                        return Card(
                          child: ListTile(
                            title: Text(
                              '${o.batchNumber} • ${o.productName}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              'Manufactured: ${o.manufacturedQty} pcs (${o.manufacturedWeight.formatGrams(trimTrailingZeros: true)}) • '
                              'Packed: ${o.packedQty} pcs • '
                              'Remaining: ${o.remainingQty} pcs (${o.remainingWeight.formatGrams(trimTrailingZeros: true)})',
                            ),
                            trailing: o.isFullyPacked
                                ? const Text(
                                    'Fully Packed',
                                    style: TextStyle(
                                      color: AppTheme.successColor,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  )
                                : FilledButton(
                                    onPressed: () =>
                                        _openPackDialog(context, ref, o),
                                    child: const Text('Pack'),
                                  ),
                          ),
                        );
                      },
                    );
                  },
                ),
                recordsAsync.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) =>
                      ErrorStateView(message: 'Failed to load history: $e'),
                  data: (records) {
                    if (records.isEmpty) {
                      return const Center(
                        child: Text(
                          'No packing records yet.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      );
                    }
                    return ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: records.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, i) {
                        final r = records[i];
                        return Card(
                          child: ListTile(
                            title: Text(
                              '${r.packingNumber} • ${r.productName}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              '${r.batchNumber} • Qty: ${r.packedQty} pcs • '
                              'Wt: ${r.packedWeight.formatGrams(trimTrailingZeros: true)} • '
                              'Packets: ${r.packetCount ?? '-'} • ${r.status.label}',
                            ),
                            trailing: r.status == PackingStatus.completed
                                ? const Icon(
                                    Icons.check_circle_outline,
                                    color: AppTheme.successColor,
                                    size: 20,
                                  )
                                : PopupMenuButton<PackingStatus>(
                                    tooltip: 'Update packing status',
                                    onSelected: (next) async {
                                      final active = await ref.read(
                                        activeBusinessProvider.future,
                                      );
                                      if (active == null) return;
                                      final deviceId = await ref
                                          .read(appSettingsRepositoryProvider)
                                          .getValue(
                                            AppSettingsRepository.keyDeviceId,
                                          );
                                      await ref
                                          .read(packingRepositoryProvider)
                                          .updatePackingStatus(
                                            businessId: active.business.id,
                                            packingId: r.id,
                                            status: next,
                                            actorProfileId: active.profile.id,
                                            deviceId: deviceId,
                                          );
                                      ref.invalidate(packingRecordsProvider);
                                      ref.invalidate(businessAuditLogsProvider);
                                      ref.invalidate(
                                        pendingOutboxCountProvider,
                                      );
                                    },
                                    itemBuilder: (context) => [
                                      for (final s in PackingStatus.values)
                                        if (s != r.status)
                                          PopupMenuItem(
                                            value: s,
                                            child: Text('Mark ${s.label}'),
                                          ),
                                    ],
                                  ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
