import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/formatters.dart';
import '../../../core/utils/precision.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/packing_record.dart';
import '../../business_setup/application/business_providers.dart';
import '../../orders/application/order_providers.dart';
import '../application/packing_providers.dart';
import '../data/sqlite_packing_repository.dart';

/// Simple readiness and packing screen.
///
/// Explicitly contains NO transporter, LR, courier, GPS, route, or
/// delivery-tracking fields.
class PackingScreen extends ConsumerStatefulWidget {
  const PackingScreen({super.key});

  @override
  ConsumerState<PackingScreen> createState() => _PackingScreenState();
}

class _PackingScreenState extends ConsumerState<PackingScreen> {
  Future<void> _showPackingDialog() async {
    final businessId = ref.read(activeBusinessIdProvider).value;
    if (businessId == null) return;
    final orders = await ref
        .read(orderRepositoryProvider)
        .listOrders(businessId: businessId);
    if (!mounted) return;
    if (orders.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Create an order before packing.')),
      );
      return;
    }

    final formKey = GlobalKey<FormState>();
    String orderId = orders.first.id;
    var status = PackingStatus.packed;
    final qtyCtrl = TextEditingController(text: '0');
    final wtCtrl = TextEditingController();
    final packetsCtrl = TextEditingController();
    final notesCtrl = TextEditingController();

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          title: const Text('Record Packing / Ready Status'),
          content: SizedBox(
            width: 500,
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: orderId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Order *'),
                    items: [
                      for (final o in orders)
                        DropdownMenuItem(
                          value: o.id,
                          child: Text(
                            '${o.orderNumber} — ${o.customerName ?? ''}',
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialogState(() => orderId = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<PackingStatus>(
                    initialValue: status,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Status'),
                    items: const [
                      DropdownMenuItem(
                        value: PackingStatus.ready,
                        child: Text('Ready for Packing'),
                      ),
                      DropdownMenuItem(
                        value: PackingStatus.packed,
                        child: Text('Packed'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialogState(() => status = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      SizedBox(
                        width: 145,
                        child: TextFormField(
                          controller: qtyCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Packed Qty',
                          ),
                          keyboardType: TextInputType.number,
                          validator: (v) => AppValidators.nonNegativeInt(
                            v,
                            fieldName: 'Packed qty',
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 165,
                        child: TextFormField(
                          controller: wtCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Packed Wt (g) *',
                          ),
                          validator: (v) {
                            final req = AppValidators.requiredText(
                              v,
                              fieldName: 'Packed weight',
                            );
                            if (req != null) return req;
                            return AppValidators.optionalNonNegativeAmount(
                              v,
                              fieldName: 'Packed weight',
                            );
                          },
                        ),
                      ),
                      SizedBox(
                        width: 145,
                        child: TextFormField(
                          controller: packetsCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Packets / Boxes',
                          ),
                          keyboardType: TextInputType.number,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Packing Notes (optional)',
                    ),
                    maxLines: 2,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                final owner = await ref
                    .read(businessRepositoryProvider)
                    .getLocalOwnerProfile();
                final today = DateTime.now()
                    .toUtc()
                    .toIso8601String()
                    .substring(0, 10);
                await ref
                    .read(packingRepositoryProvider)
                    .recordPacking(
                      RecordPackingInput(
                        businessId: businessId,
                        orderId: orderId,
                        packedDate: today,
                        packedQuantity: int.tryParse(qtyCtrl.text.trim()) ?? 0,
                        packedWeightMg: Weight.fromGramsString(
                          wtCtrl.text,
                        ).milligrams,
                        packetCount: packetsCtrl.text.trim().isEmpty
                            ? null
                            : int.tryParse(packetsCtrl.text.trim()),
                        status: status,
                        notes: notesCtrl.text,
                        packedBy: owner?.fullName,
                      ),
                      actorProfileId: owner?.id,
                    );
                ref.invalidate(packingRecordsProvider);
                ref.invalidate(ordersListProvider);
                ref.invalidate(syncHealthProvider);
                ref.invalidate(auditLogCountProvider);
                if (!dialogCtx.mounted) return;
                Navigator.of(dialogCtx).pop();
              },
              child: const Text('Save Record'),
            ),
          ],
        ),
      ),
    );
    qtyCtrl.dispose();
    wtCtrl.dispose();
    packetsCtrl.dispose();
    notesCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final recordsAsync = ref.watch(packingRecordsProvider);
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Packing & Ready Status',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Simple readiness & packing record only — no transporter, LR, or delivery tracking.',
                      style: TextStyle(fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                onPressed: _showPackingDialog,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Record Packing'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: recordsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error loading records: $e')),
              data: (records) {
                if (records.isEmpty) {
                  return const Center(child: Text('No packing records yet.'));
                }
                return ListView.separated(
                  itemCount: records.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, idx) {
                    final r = records[idx];
                    return Card(
                      child: ListTile(
                        title: Text(
                          '${r.orderNumber ?? 'Order'} • ${r.status.label}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${r.packedDate} • ${AppFormatters.weightGrams(Weight.fromMilligrams(r.packedWeightMg))}'
                          ' • Qty: ${r.packedQuantity}'
                          '${r.packetCount == null ? '' : ' • Packets: ${r.packetCount}'}'
                          '${r.notes == null ? '' : ' • ${r.notes}'}',
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
