import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/core_providers.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../../customers/application/customer_providers.dart';
import '../../payments/application/payment_providers.dart';
import '../../returns/application/return_providers.dart';
import '../application/billing_providers.dart';
import '../data/invoice_pdf_service.dart';
import '../domain/billing_models.dart';

class _InvoiceReturnsCard extends ConsumerWidget {
  const _InvoiceReturnsCard({required this.invoiceId});
  final String invoiceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(invoiceReturnsProvider(invoiceId));
    return async.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (returns) {
        if (returns.isEmpty) return const SizedBox.shrink();
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Sales Returns Against This Invoice',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                for (final r in returns)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text('${r.returnNumber} • ${r.status.label}'),
                    subtitle: Text(
                      '${r.returnDate.substring(0, 10)} • ${r.customerReason}',
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class InvoiceDetailScreen extends ConsumerWidget {
  const InvoiceDetailScreen({super.key, required this.invoiceId});

  final String invoiceId;

  Future<void> _finalize(
    BuildContext context,
    WidgetRef ref,
    InvoiceRecord inv,
  ) async {
    try {
      final active = await ref.read(activeBusinessProvider.future);
      if (active == null) return;
      final deviceId = await ref
          .read(appSettingsRepositoryProvider)
          .getValue(AppSettingsRepository.keyDeviceId);
      await ref
          .read(billingRepositoryProvider)
          .finalizeInvoice(
            businessId: active.business.id,
            invoiceId: inv.id,
            deviceCode: active.device?.deviceCode ?? 'W1',
            invoicePrefix: active.settings.invoicePrefix,
            includeFiscalYear: active.settings.invoiceNumberIncludeFy,
            actorProfileId: active.profile.id,
            deviceId: deviceId,
          );
      _refreshAll(ref, inv.id, inv.customerId);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _issueCreditNoteDialog(
    BuildContext context,
    WidgetRef ref,
    InvoiceRecord inv,
  ) async {
    final amountCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    final gstCtrl = TextEditingController(
      text: inv.items.isNotEmpty
          ? PercentageX10000(
              inv.items.first.gstRatePctX10000,
            ).format().replaceAll('%', '')
          : '0',
    );
    final formKey = GlobalKey<FormState>();
    String? error;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Issue Credit Note'),
          content: SizedBox(
            width: 420,
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Remaining creditable amount: ${MoneyPaise(inv.remainingCreditablePaise).formatInr()}\n'
                    'Note: Financial credit only — physical inventory is NOT modified.',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (error != null)
                    Text(
                      error!,
                      style: const TextStyle(color: AppTheme.dangerColor),
                    ),
                  TextFormField(
                    controller: amountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Taxable Credit Amount (₹) *',
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Required' : null,
                  ),
                  if (inv.invoiceType == InvoiceType.gst) ...[
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: gstCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'GST % Adjustment',
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: reasonCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Reason *'),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'Reason is required.'
                        : null,
                  ),
                ],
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
                  final active = await ref.read(activeBusinessProvider.future);
                  if (active == null) return;
                  final deviceId = await ref
                      .read(appSettingsRepositoryProvider)
                      .getValue(AppSettingsRepository.keyDeviceId);
                  await ref
                      .read(billingRepositoryProvider)
                      .issueCreditNote(
                        businessId: active.business.id,
                        deviceCode: active.device?.deviceCode ?? 'W1',
                        includeFiscalYear:
                            active.settings.invoiceNumberIncludeFy,
                        input: CreateCreditNoteInput(
                          invoiceId: inv.id,
                          creditDate: DateTime.now().toUtc(),
                          reason: reasonCtrl.text.trim(),
                          lines: [
                            CreateCreditNoteLineInput(
                              description:
                                  'Credit note: ${reasonCtrl.text.trim()}',
                              taxableAmountPaise: MoneyPaise.parse(
                                amountCtrl.text,
                              ).paise,
                              gstRatePctX10000:
                                  inv.invoiceType == InvoiceType.gst
                                  ? PercentageX10000.parse(gstCtrl.text).value
                                  : 0,
                            ),
                          ],
                        ),
                        actorRole: active.role,
                        actorProfileId: active.profile.id,
                        deviceId: deviceId,
                      );
                  _refreshAll(ref, inv.id, inv.customerId);
                  if (dialogContext.mounted) Navigator.of(dialogContext).pop();
                } catch (e) {
                  setDialogState(() => error = '$e');
                }
              },
              child: const Text('Issue Credit Note'),
            ),
          ],
        ),
      ),
    );
    amountCtrl.dispose();
    reasonCtrl.dispose();
    gstCtrl.dispose();
  }

  Future<void> _cancelInvoiceDialog(
    BuildContext context,
    WidgetRef ref,
    InvoiceRecord inv,
  ) async {
    final reasonCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Cancel ${inv.invoiceNumber}?'),
        content: TextField(
          controller: reasonCtrl,
          maxLines: 2,
          decoration: const InputDecoration(labelText: 'Cancellation Reason *'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.dangerColor,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Cancel Invoice'),
          ),
        ],
      ),
    );
    final reason = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    if (ok != true) return;
    try {
      final active = await ref.read(activeBusinessProvider.future);
      if (active == null) return;
      await ref
          .read(billingRepositoryProvider)
          .cancelInvoice(
            businessId: active.business.id,
            invoiceId: inv.id,
            reason: reason,
            actorRole: active.role,
            actorProfileId: active.profile.id,
          );
      _refreshAll(ref, inv.id, inv.customerId);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  void _refreshAll(WidgetRef ref, String invId, String customerId) {
    ref.invalidate(invoiceDetailProvider(invId));
    ref.invalidate(invoicesListProvider);
    ref.invalidate(billingSummaryProvider);
    ref.invalidate(customerDetailProvider(customerId));
    ref.invalidate(customerLedgerEntriesProvider(customerId));
    ref.invalidate(customerDuesListProvider);
    ref.invalidate(pendingOutboxCountProvider);
    ref.invalidate(businessAuditLogsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final invAsync = ref.watch(invoiceDetailProvider(invoiceId));

    return invAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => ErrorStateView(message: 'Failed to load invoice: $e'),
      data: (inv) {
        if (inv == null) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Invoice not found.'),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => context.go('/billing'),
                  child: const Text('Back'),
                ),
              ],
            ),
          );
        }

        final isGst = inv.invoiceType == InvoiceType.gst;
        return SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            onPressed: () => context.go('/billing'),
                            icon: const Icon(Icons.arrow_back),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                inv.invoiceNumber,
                                style: Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              Text(
                                '${inv.invoiceType.label} • ${inv.status.label} • ${inv.invoiceDate.substring(0, 10)}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () =>
                                InvoicePdfService.printInvoice(inv),
                            icon: const Icon(Icons.print_outlined, size: 18),
                            label: const Text('Print / PDF'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () =>
                                InvoicePdfService.shareInvoicePdf(inv),
                            icon: const Icon(Icons.share_outlined, size: 18),
                            label: const Text('Share'),
                          ),
                          if (inv.status == InvoiceStatus.draft)
                            FilledButton.icon(
                              onPressed: () => _finalize(context, ref, inv),
                              icon: const Icon(Icons.lock_outline, size: 18),
                              label: const Text('Finalize'),
                            ),
                          if (inv.status.isFinal &&
                              inv.status != InvoiceStatus.cancelled &&
                              inv.remainingCreditablePaise > 0)
                            OutlinedButton(
                              onPressed: () =>
                                  _issueCreditNoteDialog(context, ref, inv),
                              child: const Text('Credit Note'),
                            ),
                          if (inv.status != InvoiceStatus.cancelled)
                            TextButton(
                              style: TextButton.styleFrom(
                                foregroundColor: AppTheme.dangerColor,
                              ),
                              onPressed: () =>
                                  _cancelInvoiceDialog(context, ref, inv),
                              child: const Text('Cancel'),
                            ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Wrap(
                        spacing: 32,
                        runSpacing: 12,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'BILL TO (FROZEN SNAPSHOT)',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.champagneGold,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                inv.customerNameSnapshot,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (inv.customerAddressSnapshot != null)
                                Text(inv.customerAddressSnapshot!),
                              if (isGst && inv.customerGstinSnapshot != null)
                                Text('GSTIN: ${inv.customerGstinSnapshot}'),
                            ],
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'PAYMENT SUMMARY',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.champagneGold,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Grand Total: ${inv.grandTotal.formatInr()}',
                              ),
                              Text('Received: ${inv.paidAmount.formatInr()}'),
                              if (inv.creditNoteAmountPaise > 0)
                                Text(
                                  'Credit Notes: ${MoneyPaise(inv.creditNoteAmountPaise).formatInr()}',
                                ),
                              Text(
                                'Balance Due: ${inv.balanceDue.formatInr()}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Line Items',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          const Divider(height: 16),
                          for (final item in inv.items)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: Text(
                                '${item.productName} (${item.sku})',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                'Qty: ${item.quantity} • Gross: ${item.grossWeight.formatGrams(trimTrailingZeros: true)}'
                                '${item.touchX100 != null ? ' • Touch: ${TouchX100(item.touchX100!).format()}' : ''}'
                                ' • Taxable: ${MoneyPaise(item.taxableValuePaise).formatInr()}'
                                '${isGst ? ' • GST: ${MoneyPaise(item.cgstPaise + item.sgstPaise + item.igstPaise).formatInr()}' : ''}',
                              ),
                              trailing: Text(
                                item.lineTotal.formatInr(),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          const Divider(height: 16),
                          Text(
                            inv.amountInWords,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontStyle: FontStyle.italic,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (inv.creditNotes.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Credit Notes Issued',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            for (final cn in inv.creditNotes)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: Text(cn.creditNoteNumber),
                                subtitle: Text(
                                  '${cn.creditDate.substring(0, 10)} • ${cn.reason}',
                                ),
                                trailing: Text(
                                  MoneyPaise(cn.totalAmountPaise).formatInr(),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  _InvoiceReturnsCard(invoiceId: inv.id),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
