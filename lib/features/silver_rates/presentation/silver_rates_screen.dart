import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/providers/core_providers.dart';
import '../../../core/widgets/status_widgets.dart';
import '../../../shared/models/business_models.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../application/silver_rate_providers.dart';
import '../domain/rate_calculator.dart';
import '../domain/silver_rate_models.dart';

/// Phase 3 Silver Rate Management screen with Current Rate Dashboard and
/// immutable Rate History.
class SilverRatesScreen extends ConsumerStatefulWidget {
  const SilverRatesScreen({super.key});

  @override
  ConsumerState<SilverRatesScreen> createState() => _SilverRatesScreenState();
}

class _SilverRatesScreenState extends ConsumerState<SilverRatesScreen> {
  final _sourceFilterCtrl = TextEditingController();
  String _sourceFilter = '';

  @override
  void dispose() {
    _sourceFilterCtrl.dispose();
    super.dispose();
  }

  Future<void> _openRateEntryDialog(
    BuildContext context, {
    required ActiveBusinessSummary active,
    required SilverRateRecord? existingCurrent,
    SilverRateRecord? correctingRate,
  }) async {
    final isCorrection = correctingRate != null;
    final rateCtrl = TextEditingController();
    final sourceCtrl = TextEditingController(
      text: isCorrection ? 'Manual Correction' : 'Manual Entry',
    );
    final refCtrl = TextEditingController();
    final benchmarkCtrl = TextEditingController(
      text: correctingRate?.purityBenchmark ?? '999',
    );
    final reasonCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    var unit = RateInputUnit.kg;
    final formKey = GlobalKey<FormState>();
    String? error;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          String previewText =
              'Enter a positive rate to preview selling and fine silver rates.';
          try {
            if (rateCtrl.text.trim().isNotEmpty) {
              final raw = unit == RateInputUnit.kg
                  ? RatePerKgPaise.parse(rateCtrl.text).paisePerKg
                  : RateMicroInrPerG.parse(rateCtrl.text).microInrPerG;
              final b = RateCalculator.computeBreakdown(
                rateValue: raw,
                inputUnit: unit,
                markup: PercentageX10000(
                  active.settings.defaultSilverMarkupPctX10000,
                ),
                fineDeduction: PercentageX10000(
                  active.settings.defaultFineDeductionPctX10000,
                ),
                fineDeductionBasis: active.settings.defaultFineDeductionBasis,
                rounding: active.settings.roundingMode,
              );
              previewText =
                  'Base: ${b.basePerKg.formatInrPerKg()} (${b.basePerGram.formatInrPerGram()})\n'
                  'Selling (+${PercentageX10000(active.settings.defaultSilverMarkupPctX10000).format()} markup): ${b.sellingPerKg.formatInrPerKg()}\n'
                  'Fine Silver Valuation: ${b.finePerKg.formatInrPerKg()} (separate from markup)';
            }
          } catch (_) {
            previewText = 'Enter a valid positive number.';
          }

          return AlertDialog(
            title: Text(
              isCorrection ? 'Correct Silver Rate' : 'Enter Silver Market Rate',
            ),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Form(
                  key: formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (existingCurrent != null && !isCorrection) ...[
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppTheme.champagneGoldSoft,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: AppTheme.champagneGold.withValues(
                                alpha: 0.4,
                              ),
                            ),
                          ),
                          child: Text(
                            'Current rate (${existingCurrent.basePerKg.formatInrPerKg()}) will be preserved in history and marked superseded. Locked orders will NOT change.',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (error != null) ...[
                        Text(
                          error!,
                          style: const TextStyle(color: AppTheme.dangerColor),
                        ),
                        const SizedBox(height: 8),
                      ],
                      DropdownButtonFormField<RateInputUnit>(
                        isExpanded: true,
                        initialValue: unit,
                        decoration: const InputDecoration(
                          labelText: 'Input Unit *',
                        ),
                        items: [
                          for (final u in RateInputUnit.values)
                            DropdownMenuItem(value: u, child: Text(u.label)),
                        ],
                        onChanged: (v) {
                          if (v != null) setDialogState(() => unit = v);
                        },
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: rateCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: unit == RateInputUnit.kg
                              ? 'Market Silver Rate (₹/kg) *'
                              : 'Market Silver Rate (₹/g) *',
                          hintText: unit == RateInputUnit.kg
                              ? 'e.g. 150000'
                              : 'e.g. 150.00',
                        ),
                        onChanged: (_) => setDialogState(() {}),
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) {
                            return 'Enter market silver rate.';
                          }
                          try {
                            if (unit == RateInputUnit.kg) {
                              RatePerKgPaise.parse(v);
                            } else {
                              RateMicroInrPerG.parse(v);
                            }
                            return null;
                          } catch (_) {
                            return 'Enter a valid positive rate.';
                          }
                        },
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: benchmarkCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Purity Benchmark',
                          hintText: 'e.g. 999 or 995',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: sourceCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Rate Source *',
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Source is required.'
                            : null,
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: refCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Reference (optional)',
                          hintText: 'e.g. Bullion desk quote',
                        ),
                      ),
                      if (isCorrection) ...[
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: reasonCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Correction Reason *',
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Reason is required for corrections.'
                              : null,
                        ),
                      ],
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: notesCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          labelText: 'Notes (optional)',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8F6F1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppTheme.cardBorder),
                        ),
                        child: Text(
                          previewText,
                          style: const TextStyle(fontSize: 12),
                        ),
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
                    final raw = unit == RateInputUnit.kg
                        ? RatePerKgPaise.parse(rateCtrl.text).paisePerKg
                        : RateMicroInrPerG.parse(rateCtrl.text).microInrPerG;
                    final deviceId = await ref
                        .read(appSettingsRepositoryProvider)
                        .getValue(AppSettingsRepository.keyDeviceId);

                    await ref
                        .read(silverRateRepositoryProvider)
                        .addRate(
                          businessId: active.business.id,
                          input: CreateSilverRateInput(
                            rateValue: raw,
                            inputUnit: unit,
                            source: sourceCtrl.text,
                            sourceReference: refCtrl.text,
                            purityBenchmark: benchmarkCtrl.text,
                            effectiveAt: DateTime.now().toUtc(),
                            markupPctX10000:
                                active.settings.defaultSilverMarkupPctX10000,
                            fineDeductionPctX10000:
                                active.settings.defaultFineDeductionPctX10000,
                            fineDeductionBasis:
                                active.settings.defaultFineDeductionBasis,
                            roundingMode: active.settings.roundingMode,
                            entryType: isCorrection
                                ? RateEntryType.correction
                                : RateEntryType.manual,
                            replacesRateId: correctingRate?.id,
                            overrideReason: isCorrection
                                ? reasonCtrl.text
                                : null,
                            notes: notesCtrl.text,
                          ),
                          actorProfileId: active.profile.id,
                          deviceId: deviceId,
                        );

                    ref.invalidate(silverRateDashboardProvider);
                    ref.invalidate(silverRateHistoryProvider);
                    ref.invalidate(pendingOutboxCountProvider);
                    ref.invalidate(businessAuditLogsProvider);

                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                  } catch (e) {
                    setDialogState(() {
                      error = e.toString().replaceFirst(
                        'Invalid argument(s): ',
                        '',
                      );
                    });
                  }
                },
                child: Text(isCorrection ? 'Save Correction' : 'Save Rate'),
              ),
            ],
          );
        },
      ),
    );

    rateCtrl.dispose();
    sourceCtrl.dispose();
    refCtrl.dispose();
    benchmarkCtrl.dispose();
    reasonCtrl.dispose();
    notesCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeAsync = ref.watch(activeBusinessProvider);
    final summaryAsync = ref.watch(silverRateDashboardProvider);
    final provider = ref.watch(silverRateExternalProvider);

    return activeAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => ErrorStateView(message: 'Failed to load: $err'),
      data: (active) {
        if (active == null) {
          return const Center(child: Text('No active business selected.'));
        }
        return DefaultTabController(
          length: 2,
          child: Column(
            children: [
              const Material(
                color: Colors.white,
                child: TabBar(
                  tabs: [
                    Tab(text: 'Current Rate'),
                    Tab(text: 'Rate History'),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: TabBarView(
                  children: [
                    _CurrentRateTab(
                      active: active,
                      summaryAsync: summaryAsync,
                      providerName: provider.providerName,
                      onEnterRate: (current) => _openRateEntryDialog(
                        context,
                        active: active,
                        existingCurrent: current,
                      ),
                    ),
                    _RateHistoryTab(
                      sourceFilterCtrl: _sourceFilterCtrl,
                      sourceFilter: _sourceFilter,
                      onSourceFilterChanged: (v) =>
                          setState(() => _sourceFilter = v),
                      onCorrect: (rate) => _openRateEntryDialog(
                        context,
                        active: active,
                        existingCurrent: summaryAsync.value?.currentRate,
                        correctingRate: rate,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _CurrentRateTab extends StatelessWidget {
  const _CurrentRateTab({
    required this.active,
    required this.summaryAsync,
    required this.providerName,
    required this.onEnterRate,
  });

  final ActiveBusinessSummary active;
  final AsyncValue<SilverRateDashboardSummary> summaryAsync;
  final String providerName;
  final ValueChanged<SilverRateRecord?> onEnterRate;

  @override
  Widget build(BuildContext context) {
    return summaryAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) =>
          ErrorStateView(message: 'Could not load silver rate: $err'),
      data: (summary) {
        final rate = summary.currentRate;
        final prev = summary.previousRate;
        final freshness = summary.freshness;

        return SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (freshness == RateFreshnessStatus.unavailable)
                    const StaleRateBanner(
                      message:
                          'No silver market rate has been saved yet. Enter a manual rate to create orders accurately.',
                    )
                  else if (freshness == RateFreshnessStatus.stale)
                    StaleRateBanner(
                      message:
                          'Last saved rate is STALE (updated ${rate?.effectiveAt}). Do not treat it as a live rate — enter a fresh market rate.',
                    ),
                  const SizedBox(height: 16),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Market Rate Status: ${freshness.label}',
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            'External feed: $providerName (no unverified API or web scraping)',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      FilledButton.icon(
                        onPressed: () => onEnterRate(rate),
                        icon: const Icon(Icons.add, size: 18),
                        label: Text(
                          rate == null
                              ? 'Enter Market Rate'
                              : 'Update Market Rate',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (rate == null)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          children: [
                            const Icon(
                              Icons.trending_up_outlined,
                              size: 46,
                              color: AppTheme.champagneGold,
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'No Market Silver Rate Saved',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Works completely offline. Enter today\'s silver rate manually and the app calculates your business selling rate using your configured markup.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: () => onEnterRate(null),
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              label: const Text('Enter First Rate'),
                            ),
                          ],
                        ),
                      ),
                    )
                  else ...[
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        _RateCard(
                          label: 'Market Base Rate (${rate.purityBenchmark})',
                          primaryValue: rate.basePerKg.formatInrPerKg(),
                          secondaryValue: rate.basePerGram.formatInrPerGram(),
                          icon: Icons.show_chart,
                        ),
                        _RateCard(
                          label:
                              'Selling Rate (+${PercentageX10000(rate.markupPctX10000).format()} markup)',
                          primaryValue: rate.sellingPerKg.formatInrPerKg(),
                          secondaryValue: rate.sellingPerGram
                              .formatInrPerGram(),
                          icon: Icons.sell_outlined,
                          highlightGold: true,
                        ),
                        _RateCard(
                          label:
                              'Fine Silver Valuation (Deduction: ${PercentageX10000(rate.fineDeductionPctX10000).format()})',
                          primaryValue: rate.finePerKg.formatInrPerKg(),
                          secondaryValue:
                              'Basis: ${rate.fineDeductionBasis.label}',
                          icon: Icons.diamond_outlined,
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Snapshot Metadata',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            const Divider(height: 20),
                            _MetaRow('Source', rate.source),
                            _MetaRow('Entry Type', rate.entryType.label),
                            _MetaRow('Effective At (UTC)', rate.effectiveAt),
                            _MetaRow(
                              'Rounding Mode',
                              rate.roundingMode.dbValue,
                            ),
                            _MetaRow(
                              'Previous Market Rate',
                              prev == null
                                  ? 'None recorded yet'
                                  : '${prev.basePerKg.formatInrPerKg()} (${prev.effectiveAt.split('T').first})',
                            ),
                            if (rate.notes != null)
                              _MetaRow('Notes', rate.notes!),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RateHistoryTab extends ConsumerWidget {
  const _RateHistoryTab({
    required this.sourceFilterCtrl,
    required this.sourceFilter,
    required this.onSourceFilterChanged,
    required this.onCorrect,
  });

  final TextEditingController sourceFilterCtrl;
  final String sourceFilter;
  final ValueChanged<String> onSourceFilterChanged;
  final ValueChanged<SilverRateRecord> onCorrect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = (sourceQuery: sourceFilter, fromDate: null, toDate: null);
    final historyAsync = ref.watch(silverRateHistoryProvider(query));
    final isWide = MediaQuery.sizeOf(context).width >= 900;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: sourceFilterCtrl,
            onChanged: onSourceFilterChanged,
            decoration: const InputDecoration(
              hintText: 'Filter rate history by source or reference...',
              prefixIcon: Icon(Icons.search, size: 20),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: historyAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) =>
                  ErrorStateView(message: 'Failed to load history: $err'),
              data: (records) {
                if (records.isEmpty) {
                  return const Center(
                    child: Text(
                      'No historical silver rates found.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  );
                }

                if (isWide) {
                  return Card(
                    clipBehavior: Clip.antiAlias,
                    child: SingleChildScrollView(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          columns: const [
                            DataColumn(label: Text('Effective (UTC)')),
                            DataColumn(label: Text('Market Rate')),
                            DataColumn(label: Text('Markup')),
                            DataColumn(label: Text('Selling Rate')),
                            DataColumn(label: Text('Fine Rate')),
                            DataColumn(label: Text('Source')),
                            DataColumn(label: Text('Status')),
                            DataColumn(label: Text('Action')),
                          ],
                          rows: [
                            for (final r in records)
                              DataRow(
                                cells: [
                                  DataCell(
                                    Text(r.effectiveAt.split('T').first),
                                  ),
                                  DataCell(Text(r.basePerKg.formatInrPerKg())),
                                  DataCell(
                                    Text(
                                      PercentageX10000(
                                        r.markupPctX10000,
                                      ).format(),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      r.sellingPerKg.formatInrPerKg(),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  DataCell(Text(r.finePerKg.formatInrPerKg())),
                                  DataCell(Text(r.source)),
                                  DataCell(Text(r.status)),
                                  DataCell(
                                    TextButton(
                                      onPressed: () => onCorrect(r),
                                      child: const Text('Correct'),
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  itemCount: records.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final r = records[index];
                    return Card(
                      child: ListTile(
                        title: Text(
                          'Selling: ${r.sellingPerKg.formatInrPerKg()}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          'Market: ${r.basePerKg.formatInrPerKg()} • '
                          'Markup: ${PercentageX10000(r.markupPctX10000).format()} • '
                          '${r.source} • ${r.status}',
                        ),
                        trailing: TextButton(
                          onPressed: () => onCorrect(r),
                          child: const Text('Correct'),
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

class _RateCard extends StatelessWidget {
  const _RateCard({
    required this.label,
    required this.primaryValue,
    required this.secondaryValue,
    required this.icon,
    this.highlightGold = false,
  });

  final String label;
  final String primaryValue;
  final String secondaryValue;
  final IconData icon;
  final bool highlightGold;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 290,
      child: Card(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: highlightGold ? AppTheme.champagneGold : AppTheme.cardBorder,
            width: highlightGold ? 1.4 : 1,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    icon,
                    size: 18,
                    color: highlightGold
                        ? AppTheme.champagneGold
                        : AppTheme.navy,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                primaryValue,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                secondaryValue,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 190,
            child: Text(
              label,
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }
}
