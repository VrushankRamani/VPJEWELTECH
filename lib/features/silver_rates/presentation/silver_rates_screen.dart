import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/precision.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/silver_rate.dart';
import '../../business_setup/application/business_providers.dart';
import '../../customers/application/customer_providers.dart';
import '../application/silver_rate_providers.dart';
import '../data/live_silver_rate_api_service.dart';
import '../data/sqlite_silver_rate_repository.dart';

class SilverRatesScreen extends ConsumerStatefulWidget {
  const SilverRatesScreen({super.key});

  @override
  ConsumerState<SilverRatesScreen> createState() => _SilverRatesScreenState();
}

class _SilverRatesScreenState extends ConsumerState<SilverRatesScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  bool _fetchingLive = false;

  Future<void> _fetchLiveRate() async {
    final businessId = ref.read(activeBusinessIdProvider).value;
    if (businessId == null) return;
    setState(() => _fetchingLive = true);
    try {
      const api = LiveSilverRateApiService();
      final quote = await api.fetchCurrentInrPerKg();
      final owner = await ref
          .read(businessRepositoryProvider)
          .getLocalOwnerProfile();
      await ref
          .read(silverRateRepositoryProvider)
          .recordRate(
            RecordSilverRateInput(
              businessId: businessId,
              baseRatePaisePerKg: quote.baseRatePaisePerKg,
              sourceType: RateSourceType.provider,
              sourceName: quote.sourceName,
              fetchedAtIso: quote.fetchedAtIso,
            ),
            actorProfileId: owner?.id,
          );
      ref.invalidate(latestSilverRateProvider);
      ref.invalidate(silverRateHistoryProvider);
      ref.invalidate(syncHealthProvider);
      if (!mounted) return;
      final inrKg = AppFormatters.money(
        Money.fromPaise(quote.baseRatePaisePerKg),
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Live spot rate saved: $inrKg/kg '
            '(XAG \$${quote.usdPerTroyOunce}/oz x Rs.${quote.usdToInr}/USD). '
            'Verify local bullion/MCX rate before invoicing.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not fetch live rate (offline or API unavailable). Use manual entry. ($e)',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _fetchingLive = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _showManualRateDialog() async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _ManualRateDialog(),
    );
  }

  Future<void> _showRateRuleDialog() async {
    final businessId = ref.read(activeBusinessIdProvider).value;
    if (businessId == null) return;
    final formKey = GlobalKey<FormState>();
    var scope = RateRuleScope.customer;
    final scopeIdCtrl = TextEditingController();
    final markupCtrl = TextEditingController();
    final notesCtrl = TextEditingController();

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          title: const Text('Add Markup Rate Rule'),
          content: SizedBox(
            width: 460,
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<RateRuleScope>(
                    initialValue: scope,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Scope'),
                    items: [
                      for (final s in RateRuleScope.values)
                        DropdownMenuItem(value: s, child: Text(s.label)),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialogState(() => scope = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  if (scope != RateRuleScope.defaultRule)
                    TextFormField(
                      controller: scopeIdCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Target ID (Customer / Product / Category)',
                      ),
                    ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: markupCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Markup Percentage (%) *',
                    ),
                    validator: (v) {
                      final req = AppValidators.requiredText(
                        v,
                        fieldName: 'Markup',
                      );
                      if (req != null) return req;
                      return AppValidators.nonNegativePercent(v);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(labelText: 'Notes'),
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
                    .read(silverRateRepositoryProvider)
                    .createRateRule(
                      CreateRateRuleInput(
                        businessId: businessId,
                        scopeType: scope,
                        scopeId: scopeIdCtrl.text,
                        markupBps: PercentageBps.fromPercentString(
                          markupCtrl.text,
                        ).bps,
                        effectiveFrom: today,
                        notes: notesCtrl.text,
                      ),
                      actorProfileId: owner?.id,
                    );
                ref.invalidate(rateRulesProvider);
                ref.invalidate(syncHealthProvider);
                if (!dialogCtx.mounted) return;
                Navigator.of(dialogCtx).pop();
              },
              child: const Text('Save Rule'),
            ),
          ],
        ),
      ),
    );
    scopeIdCtrl.dispose();
    markupCtrl.dispose();
    notesCtrl.dispose();
  }

  Future<void> _showRateLockDialog() async {
    final businessId = ref.read(activeBusinessIdProvider).value;
    if (businessId == null) return;
    final customers = await ref
        .read(customerRepositoryProvider)
        .listCustomers(businessId: businessId, isActive: true);
    if (!mounted) return;
    if (customers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add an active customer first.')),
      );
      return;
    }

    final formKey = GlobalKey<FormState>();
    String customerId = customers.first.id;
    final rateCtrl = TextEditingController();
    final weightCtrl = TextEditingController();
    final purityCtrl = TextEditingController(text: '999');
    final sourceRefCtrl = TextEditingController();
    final notesCtrl = TextEditingController();

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          title: const Text('Create Immutable Rate Lock'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: customerId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Customer *',
                      ),
                      items: [
                        for (final c in customers)
                          DropdownMenuItem(
                            value: c.id,
                            child: Text(c.businessName),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) setDialogState(() => customerId = v);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: rateCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Locked Rate (₹ / kg) *',
                      ),
                      validator: (v) {
                        final req = AppValidators.requiredText(
                          v,
                          fieldName: 'Locked rate',
                        );
                        if (req != null) return req;
                        try {
                          if (Money.fromRupeesString(v!).paise <= 0) {
                            return 'Rate must be positive.';
                          }
                        } catch (_) {
                          return 'Enter a valid rate.';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        SizedBox(
                          width: 190,
                          child: TextFormField(
                            controller: weightCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Covered Weight (g)',
                            ),
                            validator: (v) =>
                                AppValidators.optionalNonNegativeAmount(
                                  v,
                                  fieldName: 'Weight',
                                ),
                          ),
                        ),
                        SizedBox(
                          width: 150,
                          child: TextFormField(
                            controller: purityCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Purity Basis',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: sourceRefCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Source / Agreement Ref',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(labelText: 'Notes'),
                      maxLines: 2,
                    ),
                  ],
                ),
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
                final wtMg = weightCtrl.text.trim().isEmpty
                    ? null
                    : Weight.fromGramsString(weightCtrl.text).milligrams;
                await ref
                    .read(silverRateRepositoryProvider)
                    .createRateLock(
                      CreateRateLockInput(
                        businessId: businessId,
                        customerId: customerId,
                        purityBasis: purityCtrl.text,
                        lockedRatePaisePerKg: Money.fromRupeesString(
                          rateCtrl.text,
                        ).paise,
                        rateSourceRef: sourceRefCtrl.text,
                        totalWeightMg: wtMg,
                        notes: notesCtrl.text,
                      ),
                      actorProfileId: owner?.id,
                    );
                ref.invalidate(rateLocksProvider);
                ref.invalidate(syncHealthProvider);
                ref.invalidate(auditLogCountProvider);
                if (!dialogCtx.mounted) return;
                Navigator.of(dialogCtx).pop();
              },
              child: const Text('Lock Rate'),
            ),
          ],
        ),
      ),
    );
    rateCtrl.dispose();
    weightCtrl.dispose();
    purityCtrl.dispose();
    sourceRefCtrl.dispose();
    notesCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final latest = ref.watch(latestSilverRateProvider).value;
    final settings = ref.watch(activeBusinessSettingsProvider).value;
    final threshold = settings?.staleRateThresholdMinutes ?? 1440;
    final isStale =
        latest == null || latest.isStale(thresholdMinutes: threshold);
    final historyAsync = ref.watch(silverRateHistoryProvider);
    final rulesAsync = ref.watch(rateRulesProvider);
    final locksAsync = ref.watch(rateLocksProvider);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isStale
                  ? AppTheme.warning.withValues(alpha: 0.1)
                  : AppTheme.success.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isStale
                    ? AppTheme.warning.withValues(alpha: 0.35)
                    : AppTheme.success.withValues(alpha: 0.3),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      isStale
                          ? Icons.warning_amber_rounded
                          : Icons.check_circle,
                      color: isStale ? AppTheme.warning : AppTheme.success,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        latest == null
                            ? 'No silver rate recorded yet. Fetch indicative live spot rate or enter manually.'
                            : '${isStale ? 'STALE RATE — ' : ''}'
                                  'Base: ${AppFormatters.money(Money.fromPaise(latest.baseRatePaisePerKg))}/kg  •  '
                                  'Selling: ₹${RatePerGram.fromE4(latest.effectiveSellingE4PerG).toRupeesPerGramDecimal()}/g '
                                  '(${AppFormatters.percentFromBps(latest.markupBpsApplied)} markup)  •  '
                                  'Updated: ${AppFormatters.formatIsoDateTime(latest.fetchedAt)}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _fetchingLive ? null : _fetchLiveRate,
                      icon: _fetchingLive
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.cloud_download_outlined, size: 16),
                      label: const Text('Fetch Live Rate'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _showManualRateDialog,
                      icon: const Icon(Icons.edit, size: 16),
                      label: const Text('Enter Rate'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Live API uses free keyless XAG (gold-api.com) + USD/INR (Frankfurter ECB). Indicative spot only — confirm local MCX/bullion rate before invoicing.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        TabBar(
          controller: _tabController,
          tabs: const [
            Tab(text: 'Rate History'),
            Tab(text: 'Markup Rules'),
            Tab(text: 'Rate Locks'),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              // Rate History
              historyAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('Error: $e')),
                data: (rates) {
                  if (rates.isEmpty) {
                    return const Center(
                      child: Text('No rate history recorded yet.'),
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: rates.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, idx) {
                      final r = rates[idx];
                      return Card(
                        child: ListTile(
                          title: Text(
                            '${AppFormatters.money(Money.fromPaise(r.baseRatePaisePerKg))}/kg (${r.purityBenchmark}) • ${r.status.label}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            'Selling: ₹${RatePerGram.fromE4(r.effectiveSellingE4PerG).toRupeesPerGramDecimal()}/g '
                            '(${AppFormatters.percentFromBps(r.markupBpsApplied)} markup) • '
                            '${r.sourceName} • ${AppFormatters.formatIsoDateTime(r.fetchedAt)}'
                            '${r.overrideReason == null ? '' : ' • Override: ${r.overrideReason}'}',
                          ),
                        ),
                      );
                    },
                  );
                },
              ),

              // Markup Rules
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            (settings?.enableCustomerSpecificRates ?? false)
                                ? 'Custom markup rules are ENABLED in Settings.'
                                : 'Custom markup rules are DISABLED in Settings (using default ${AppFormatters.percentFromBps(settings?.defaultMarkupBps ?? 0)}).',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        FilledButton.icon(
                          onPressed: _showRateRuleDialog,
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Add Rule'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: rulesAsync.when(
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (e, _) => Center(child: Text('Error: $e')),
                        data: (rules) {
                          if (rules.isEmpty) {
                            return const Center(
                              child: Text('No custom markup rules yet.'),
                            );
                          }
                          return ListView.separated(
                            itemCount: rules.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, idx) {
                              final r = rules[idx];
                              return Card(
                                child: ListTile(
                                  title: Text(
                                    '${r.scopeType.label}: ${AppFormatters.percentFromBps(r.markupBps)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    'Target: ${r.scopeId ?? 'All'} • From: ${r.effectiveFrom}',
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
              ),

              // Rate Locks
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.icon(
                        onPressed: _showRateLockDialog,
                        icon: const Icon(Icons.lock_outline, size: 16),
                        label: const Text('New Rate Lock'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: locksAsync.when(
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (e, _) => Center(child: Text('Error: $e')),
                        data: (locks) {
                          if (locks.isEmpty) {
                            return const Center(
                              child: Text('No customer rate locks yet.'),
                            );
                          }
                          return ListView.separated(
                            itemCount: locks.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, idx) {
                              final l = locks[idx];
                              return Card(
                                child: ListTile(
                                  title: Text(
                                    '${l.lockNumber} • ${l.customerName ?? 'Customer'} • ${l.status.label}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    'Locked: ${AppFormatters.money(Money.fromPaise(l.lockedRatePaisePerKg))}/kg '
                                    '(₹${RatePerGram.fromE4(l.lockedRateE4PerG).toRupeesPerGramDecimal()}/g) • '
                                    '${l.remainingWeightMg == null ? 'Open weight' : 'Remaining: ${AppFormatters.weightGrams(Weight.fromMilligrams(l.remainingWeightMg!))}'}',
                                  ),
                                  trailing: l.status == RateLockStatus.cancelled
                                      ? null
                                      : TextButton(
                                          onPressed: () async {
                                            final reasonCtrl =
                                                TextEditingController();
                                            final ok = await showDialog<bool>(
                                              context: context,
                                              builder: (dCtx) => AlertDialog(
                                                title: const Text(
                                                  'Cancel Rate Lock',
                                                ),
                                                content: TextField(
                                                  controller: reasonCtrl,
                                                  decoration: const InputDecoration(
                                                    labelText:
                                                        'Cancellation Reason *',
                                                  ),
                                                ),
                                                actions: [
                                                  TextButton(
                                                    onPressed: () =>
                                                        Navigator.of(
                                                          dCtx,
                                                        ).pop(false),
                                                    child: const Text('Back'),
                                                  ),
                                                  FilledButton(
                                                    onPressed: () =>
                                                        Navigator.of(
                                                          dCtx,
                                                        ).pop(true),
                                                    child: const Text(
                                                      'Confirm Cancel',
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            );
                                            if (ok == true &&
                                                reasonCtrl.text
                                                    .trim()
                                                    .isNotEmpty) {
                                              final owner = await ref
                                                  .read(
                                                    businessRepositoryProvider,
                                                  )
                                                  .getLocalOwnerProfile();
                                              await ref
                                                  .read(
                                                    silverRateRepositoryProvider,
                                                  )
                                                  .cancelRateLock(
                                                    businessId: l.businessId,
                                                    rateLockId: l.id,
                                                    reason: reasonCtrl.text,
                                                    actorProfileId: owner?.id,
                                                  );
                                              ref.invalidate(rateLocksProvider);
                                              ref.invalidate(
                                                syncHealthProvider,
                                              );
                                            }
                                            reasonCtrl.dispose();
                                          },
                                          child: const Text('Cancel Lock'),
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
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ManualRateDialog extends ConsumerStatefulWidget {
  const _ManualRateDialog();

  @override
  ConsumerState<_ManualRateDialog> createState() => _ManualRateDialogState();
}

class _ManualRateDialogState extends ConsumerState<_ManualRateDialog> {
  final _formKey = GlobalKey<FormState>();
  final _rateCtrl = TextEditingController();
  final _purityCtrl = TextEditingController(text: '999');
  final _sourceCtrl = TextEditingController(text: 'Manual entry');
  final _markupOverrideCtrl = TextEditingController();
  final _reasonCtrl = TextEditingController();
  var _unit = 'kg';
  String? _error;

  @override
  void dispose() {
    _rateCtrl.dispose();
    _purityCtrl.dispose();
    _sourceCtrl.dispose();
    _markupOverrideCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(activeBusinessSettingsProvider).value;
    String preview = '—';
    try {
      if (_rateCtrl.text.trim().isNotEmpty) {
        final rawRupees = Money.fromRupeesString(_rateCtrl.text);
        if (rawRupees.paise > 0) {
          final kgPaise = _unit == 'kg'
              ? rawRupees.paise
              : rawRupees.paise * 1000;
          final baseKg = RatePerKg.fromPaise(kgPaise);
          final markupBps = _markupOverrideCtrl.text.trim().isEmpty
              ? (settings?.defaultMarkupBps ?? 0)
              : PercentageBps.fromPercentString(_markupOverrideCtrl.text).bps;
          final sellKg = SilverCalculator.applyMarkupToKgRate(
            baseRate: baseKg,
            markup: PercentageBps.fromBps(markupBps),
          );
          preview =
              'Base: ₹${Money.fromPaise(baseKg.paisePerKg).toRupeesDecimal()}/kg '
              '(${sellKg.toRatePerGram().toRupeesPerGramDecimal()} ₹/g selling with '
              '${AppFormatters.percentFromBps(markupBps)} markup)';
        }
      }
    } catch (_) {}

    return AlertDialog(
      title: const Text('Enter Silver Market Rate'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    SizedBox(
                      width: 240,
                      child: TextFormField(
                        controller: _rateCtrl,
                        decoration: InputDecoration(
                          labelText: _unit == 'kg'
                              ? 'Base Rate (₹ / kg) *'
                              : 'Base Rate (₹ / g) *',
                        ),
                        onChanged: (_) => setState(() {}),
                        validator: (v) {
                          final req = AppValidators.requiredText(
                            v,
                            fieldName: 'Rate',
                          );
                          if (req != null) return req;
                          try {
                            final m = Money.fromRupeesString(v!);
                            if (m.paise <= 0) {
                              return 'Rate must be greater than zero.';
                            }
                          } catch (_) {
                            return 'Enter a valid positive rate.';
                          }
                          return null;
                        },
                      ),
                    ),
                    SizedBox(
                      width: 120,
                      child: DropdownButtonFormField<String>(
                        initialValue: _unit,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Unit'),
                        items: const [
                          DropdownMenuItem(value: 'kg', child: Text('kg')),
                          DropdownMenuItem(value: 'g', child: Text('g')),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _unit = v);
                        },
                      ),
                    ),
                    SizedBox(
                      width: 120,
                      child: TextFormField(
                        controller: _purityCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Benchmark',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _sourceCtrl,
                  decoration: const InputDecoration(labelText: 'Rate Source'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _markupOverrideCtrl,
                  decoration: InputDecoration(
                    labelText: 'Selling Markup % Override (optional)',
                    helperText:
                        'Leave blank to use default (${AppFormatters.percentFromBps(settings?.defaultMarkupBps ?? 0)})',
                  ),
                  onChanged: (_) => setState(() {}),
                  validator: AppValidators.nonNegativePercent,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _reasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Override Reason (required if overriding)',
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  preview,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () async {
            if (!_formKey.currentState!.validate()) return;
            final businessId = ref.read(activeBusinessIdProvider).value;
            if (businessId == null) return;
            try {
              final owner = await ref
                  .read(businessRepositoryProvider)
                  .getLocalOwnerProfile();
              final raw = Money.fromRupeesString(_rateCtrl.text);
              final baseKgPaise = _unit == 'kg' ? raw.paise : raw.paise * 1000;
              final markupOverride = _markupOverrideCtrl.text.trim().isEmpty
                  ? null
                  : PercentageBps.fromPercentString(
                      _markupOverrideCtrl.text,
                    ).bps;
              await ref
                  .read(silverRateRepositoryProvider)
                  .recordRate(
                    RecordSilverRateInput(
                      businessId: businessId,
                      baseRatePaisePerKg: baseKgPaise,
                      unit: _unit,
                      purityBenchmark: _purityCtrl.text,
                      sourceName: _sourceCtrl.text,
                      markupBpsOverride: markupOverride,
                      overrideReason: _reasonCtrl.text,
                    ),
                    actorProfileId: owner?.id,
                  );
              ref.invalidate(latestSilverRateProvider);
              ref.invalidate(silverRateHistoryProvider);
              ref.invalidate(syncHealthProvider);
              ref.invalidate(auditLogCountProvider);
              if (!context.mounted) return;
              Navigator.of(context).pop();
            } catch (e) {
              setState(() => _error = '$e');
            }
          },
          child: const Text('Save Rate'),
        ),
      ],
    );
  }
}
