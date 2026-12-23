import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/utils/precision.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/business_enums.dart';
import '../../../shared/repositories/business_repository.dart';
import '../application/business_providers.dart';

/// First-run local business setup wizard (and "Add another business" flow).
///
/// Runs completely offline and persists business, local owner profile, owner
/// membership, synced default settings, device-local `device_series_code`,
/// audit log, and outbox queue entries in one SQLite transaction.
class BusinessSetupScreen extends ConsumerStatefulWidget {
  const BusinessSetupScreen({super.key, this.isAdditionalBusiness = false});

  final bool isAdditionalBusiness;

  @override
  ConsumerState<BusinessSetupScreen> createState() =>
      _BusinessSetupScreenState();
}

class _BusinessSetupScreenState extends ConsumerState<BusinessSetupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _businessNameCtrl = TextEditingController();
  final _ownerNameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _gstinCtrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  final _stateCtrl = TextEditingController();
  final _pinCodeCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _invoicePrefixCtrl = TextEditingController(text: 'INV');
  final _deviceCodeCtrl = TextEditingController(text: 'D1');
  final _defaultMarkupCtrl = TextEditingController(text: '0');

  WeightUnit _weightUnit = WeightUnit.gram;
  RoundingPolicy _roundingPolicy = RoundingPolicy.halfUp;
  bool _enableGst = true;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _prefillDefaults();
  }

  Future<void> _prefillDefaults() async {
    final repo = ref.read(businessRepositoryProvider);
    final deviceCode = await repo.getDeviceSeriesCode();
    final owner = await repo.getLocalOwnerProfile();
    if (!mounted) return;
    setState(() {
      _deviceCodeCtrl.text = deviceCode;
      if (owner != null && widget.isAdditionalBusiness) {
        _ownerNameCtrl.text = owner.fullName;
      }
    });
  }

  @override
  void dispose() {
    _businessNameCtrl.dispose();
    _ownerNameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _gstinCtrl.dispose();
    _cityCtrl.dispose();
    _stateCtrl.dispose();
    _pinCodeCtrl.dispose();
    _addressCtrl.dispose();
    _invoicePrefixCtrl.dispose();
    _deviceCodeCtrl.dispose();
    _defaultMarkupCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      final markupText = _defaultMarkupCtrl.text.trim();
      final markupBps = markupText.isEmpty
          ? 0
          : PercentageBps.fromPercentString(markupText).bps;

      await ref
          .read(businessesProvider.notifier)
          .createBusiness(
            CreateBusinessInput(
              businessName: _businessNameCtrl.text,
              ownerName: _ownerNameCtrl.text,
              phone: _phoneCtrl.text,
              email: _emailCtrl.text,
              gstin: _gstinCtrl.text,
              city: _cityCtrl.text,
              state: _stateCtrl.text,
              pinCode: _pinCodeCtrl.text,
              address: _addressCtrl.text,
              defaultWeightUnit: _weightUnit,
              enableGst: _enableGst,
              defaultGstBps: _enableGst ? 300 : 0,
              defaultMarkupBps: markupBps,
              roundingPolicy: _roundingPolicy,
              invoicePrefix: _invoicePrefixCtrl.text,
              deviceSeriesCode: _deviceCodeCtrl.text,
            ),
          );

      if (!mounted) return;
      context.go('/dashboard');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not save business: $e';
      });
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: widget.isAdditionalBusiness
          ? AppBar(title: const Text('Add Another Business'))
          : null,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: scheme.primary,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(
                                Icons.diamond_outlined,
                                color: scheme.onPrimary,
                                size: 28,
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.isAdditionalBusiness
                                        ? 'New Business Profile'
                                        : 'Silver Wholesale Setup',
                                    style: theme.textTheme.headlineSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Create your local business workspace. Works fully offline — no internet or paid account required.',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                        const Divider(),
                        const SizedBox(height: 20),
                        Text(
                          'Business & Owner Details',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 16,
                          runSpacing: 16,
                          children: [
                            SizedBox(
                              width: 310,
                              child: TextFormField(
                                controller: _businessNameCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Business / Shop Name *',
                                  hintText: 'e.g., Shree Silver Works',
                                ),
                                validator: (v) => AppValidators.requiredText(
                                  v,
                                  fieldName: 'Business name',
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 310,
                              child: TextFormField(
                                controller: _ownerNameCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Owner Name *',
                                ),
                                validator: (v) => AppValidators.requiredText(
                                  v,
                                  fieldName: 'Owner name',
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 310,
                              child: TextFormField(
                                controller: _phoneCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Phone',
                                ),
                                keyboardType: TextInputType.phone,
                              ),
                            ),
                            SizedBox(
                              width: 310,
                              child: TextFormField(
                                controller: _emailCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Email (optional)',
                                ),
                                keyboardType: TextInputType.emailAddress,
                                validator: AppValidators.optionalEmail,
                              ),
                            ),
                            SizedBox(
                              width: 310,
                              child: TextFormField(
                                controller: _gstinCtrl,
                                textCapitalization:
                                    TextCapitalization.characters,
                                decoration: const InputDecoration(
                                  labelText: 'GSTIN (optional)',
                                ),
                                validator: AppValidators.optionalGstin,
                              ),
                            ),
                            SizedBox(
                              width: 310,
                              child: TextFormField(
                                controller: _cityCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'City',
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 310,
                              child: TextFormField(
                                controller: _stateCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'State',
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 310,
                              child: TextFormField(
                                controller: _pinCodeCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'PIN Code (optional)',
                                ),
                                keyboardType: TextInputType.number,
                                validator: AppValidators.optionalPinCode,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: _addressCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Business Address (optional)',
                          ),
                          maxLines: 2,
                        ),
                        const SizedBox(height: 24),
                        Text(
                          'Default Preferences (Configurable Anytime)',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 16,
                          runSpacing: 16,
                          children: [
                            SizedBox(
                              width: 240,
                              child: DropdownButtonFormField<WeightUnit>(
                                initialValue: _weightUnit,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Weight Unit',
                                ),
                                items: [
                                  for (final unit in WeightUnit.values)
                                    DropdownMenuItem(
                                      value: unit,
                                      child: Text(
                                        unit.label,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                ],
                                onChanged: (v) {
                                  if (v != null) {
                                    setState(() => _weightUnit = v);
                                  }
                                },
                              ),
                            ),
                            SizedBox(
                              width: 280,
                              child: DropdownButtonFormField<RoundingPolicy>(
                                initialValue: _roundingPolicy,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Rounding Policy',
                                ),
                                items: [
                                  for (final p in RoundingPolicy.values)
                                    DropdownMenuItem(
                                      value: p,
                                      child: Text(
                                        p.label,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                ],
                                onChanged: (v) {
                                  if (v != null) {
                                    setState(() => _roundingPolicy = v);
                                  }
                                },
                              ),
                            ),
                            SizedBox(
                              width: 180,
                              child: TextFormField(
                                controller: _defaultMarkupCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Default Markup %',
                                ),
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                validator: AppValidators.nonNegativePercent,
                              ),
                            ),
                            SizedBox(
                              width: 180,
                              child: TextFormField(
                                controller: _invoicePrefixCtrl,
                                textCapitalization:
                                    TextCapitalization.characters,
                                decoration: const InputDecoration(
                                  labelText: 'Invoice Prefix',
                                ),
                                validator: (v) => AppValidators.requiredText(
                                  v,
                                  fieldName: 'Invoice prefix',
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 220,
                              child: TextFormField(
                                controller: _deviceCodeCtrl,
                                textCapitalization:
                                    TextCapitalization.characters,
                                decoration: const InputDecoration(
                                  labelText: 'Device Series Code *',
                                  helperText: 'Device-local (never synced)',
                                ),
                                validator: AppValidators.deviceSeriesCode,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Enable GST billing by default'),
                          subtitle: const Text(
                            'Both GST and non-GST modes stay configurable per invoice.',
                          ),
                          value: _enableGst,
                          onChanged: (v) => setState(() => _enableGst = v),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Text(_error!, style: TextStyle(color: scheme.error)),
                        ],
                        const SizedBox(height: 24),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (widget.isAdditionalBusiness) ...[
                              OutlinedButton(
                                onPressed: _isSaving
                                    ? null
                                    : () => context.pop(),
                                child: const Text('Cancel'),
                              ),
                              const SizedBox(width: 12),
                            ],
                            FilledButton.icon(
                              onPressed: _isSaving ? null : _submit,
                              icon: _isSaving
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.check_circle_outline),
                              label: Text(
                                widget.isAdditionalBusiness
                                    ? 'Create Business'
                                    : 'Save & Open Dashboard',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
