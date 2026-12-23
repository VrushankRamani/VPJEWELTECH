import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/core_providers.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/precision_values.dart';
import '../../../shared/repositories/app_settings_repository.dart';
import '../application/customer_providers.dart';
import '../domain/customer_models.dart';

class CustomerFormScreen extends ConsumerStatefulWidget {
  const CustomerFormScreen({super.key, this.customerId});

  final String? customerId;

  bool get isEditing => customerId != null;

  @override
  ConsumerState<CustomerFormScreen> createState() => _CustomerFormScreenState();
}

class _CustomerFormScreenState extends ConsumerState<CustomerFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _contactCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _altPhoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _gstinCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  final _stateCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  final _creditLimitCtrl = TextEditingController();
  final _paymentTermsCtrl = TextEditingController();
  final _openingAmountCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  OpeningBalanceType _openingType = OpeningBalanceType.zero;
  bool _isActive = true;
  bool _loading = false;
  bool _saving = false;
  bool _dirty = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.isEditing) {
      _loadCustomer();
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _contactCtrl.dispose();
    _phoneCtrl.dispose();
    _altPhoneCtrl.dispose();
    _emailCtrl.dispose();
    _gstinCtrl.dispose();
    _addressCtrl.dispose();
    _cityCtrl.dispose();
    _stateCtrl.dispose();
    _pinCtrl.dispose();
    _creditLimitCtrl.dispose();
    _paymentTermsCtrl.dispose();
    _openingAmountCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  void _markDirty() {
    if (!_dirty) setState(() => _dirty = true);
  }

  Future<void> _loadCustomer() async {
    setState(() => _loading = true);
    try {
      final active = await ref.read(activeBusinessProvider.future);
      if (active == null) return;
      final customer = await ref
          .read(customerRepositoryProvider)
          .getById(
            businessId: active.business.id,
            customerId: widget.customerId!,
          );
      if (customer == null) {
        setState(() => _error = 'Customer not found.');
        return;
      }
      _nameCtrl.text = customer.name;
      _contactCtrl.text = customer.contactPerson ?? '';
      _phoneCtrl.text = customer.phone;
      _altPhoneCtrl.text = customer.alternatePhone ?? '';
      _emailCtrl.text = customer.email ?? '';
      _gstinCtrl.text = customer.gstin ?? '';
      _addressCtrl.text = customer.billingAddress ?? '';
      _cityCtrl.text = customer.city ?? '';
      _stateCtrl.text = customer.state ?? '';
      _pinCtrl.text = customer.pinCode ?? '';
      _creditLimitCtrl.text = customer.creditLimitPaise == null
          ? ''
          : MoneyPaise(
              customer.creditLimitPaise!,
            ).formatInr(includeSymbol: false).replaceAll(',', '');
      _paymentTermsCtrl.text = customer.paymentTermsDays?.toString() ?? '';
      _openingType = OpeningBalanceType.fromSignedPaise(
        customer.openingBalancePaise,
      );
      _openingAmountCtrl.text = customer.openingBalancePaise == 0
          ? ''
          : MoneyPaise(
              customer.openingBalancePaise.abs(),
            ).formatInr(includeSymbol: false).replaceAll(',', '');
      _notesCtrl.text = customer.notes ?? '';
      _isActive = customer.isActive;
      _dirty = false;
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<bool> _confirmDiscard() async {
    if (!_dirty || _saving) return true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard unsaved changes?'),
        content: const Text(
          'You have unsaved customer edits. Leaving now will discard them.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep Editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    return discard ?? false;
  }

  Future<bool> _confirmDuplicates(List<DuplicateCustomerMatch> matches) async {
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Possible Duplicate Customer'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'An existing customer shares the same mobile number or GSTIN:',
              ),
              const SizedBox(height: 10),
              for (final m in matches)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    '• ${m.customer.name} (${m.customer.phone}'
                    '${m.customer.gstin != null ? ', GSTIN ${m.customer.gstin}' : ''})'
                    ' — matched '
                    '${[if (m.matchedPhone) 'mobile', if (m.matchedGstin) 'GSTIN'].join(' & ')}',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              const SizedBox(height: 6),
              const Text(
                'Do you still want to save this customer record?',
                style: TextStyle(fontWeight: FontWeight.w500),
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
            child: const Text('Save Anyway'),
          ),
        ],
      ),
    );
    return proceed ?? false;
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final active = await ref.read(activeBusinessProvider.future);
      if (active == null) throw StateError('No active business selected.');

      final creditLimit = _creditLimitCtrl.text.trim().isEmpty
          ? null
          : MoneyPaise.parse(_creditLimitCtrl.text).paise;
      final paymentTerms = _paymentTermsCtrl.text.trim().isEmpty
          ? null
          : int.parse(_paymentTermsCtrl.text.trim());
      final openingMagnitude =
          _openingType == OpeningBalanceType.zero ||
              _openingAmountCtrl.text.trim().isEmpty
          ? MoneyPaise.zero
          : MoneyPaise.parse(_openingAmountCtrl.text);
      final signedOpening = _openingType.toSignedPaise(openingMagnitude).paise;

      final repo = ref.read(customerRepositoryProvider);
      final duplicates = await repo.findDuplicates(
        businessId: active.business.id,
        phone: _phoneCtrl.text,
        gstin: _gstinCtrl.text,
        excludeCustomerId: widget.customerId,
      );
      if (duplicates.isNotEmpty && mounted) {
        final proceed = await _confirmDuplicates(duplicates);
        if (!proceed) {
          setState(() => _saving = false);
          return;
        }
      }

      final input = CustomerInput(
        name: _nameCtrl.text,
        phone: _phoneCtrl.text,
        contactPerson: _contactCtrl.text,
        alternatePhone: _altPhoneCtrl.text,
        email: _emailCtrl.text,
        gstin: _gstinCtrl.text,
        billingAddress: _addressCtrl.text,
        city: _cityCtrl.text,
        state: _stateCtrl.text,
        pinCode: _pinCtrl.text,
        openingBalancePaise: signedOpening,
        creditLimitPaise: creditLimit,
        paymentTermsDays: paymentTerms,
        notes: _notesCtrl.text,
        isActive: _isActive,
      );

      final deviceId = await ref
          .read(appSettingsRepositoryProvider)
          .getValue(AppSettingsRepository.keyDeviceId);

      final saved = widget.isEditing
          ? await repo.updateCustomer(
              businessId: active.business.id,
              customerId: widget.customerId!,
              input: input,
              actorProfileId: active.profile.id,
              deviceId: deviceId,
            )
          : await repo.createCustomer(
              businessId: active.business.id,
              input: input,
              actorProfileId: active.profile.id,
              deviceId: deviceId,
            );

      ref.invalidate(customersListProvider);
      ref.invalidate(customerDetailProvider(saved.id));
      ref.invalidate(customerLedgerEntriesProvider(saved.id));
      ref.invalidate(pendingOutboxCountProvider);
      ref.invalidate(businessAuditLogsProvider);

      _dirty = false;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.isEditing ? 'Customer updated.' : 'Customer added.',
            ),
          ),
        );
        context.go('/customers/${saved.id}');
      }
    } catch (e) {
      setState(() {
        _error = e
            .toString()
            .replaceFirst('Invalid argument(s): ', '')
            .replaceFirst('FormatException: ', '');
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final ok = await _confirmDiscard();
        if (ok && context.mounted) {
          context.pop();
        }
      },
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Form(
                        key: _formKey,
                        onChanged: _markDirty,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                IconButton(
                                  tooltip: 'Back',
                                  onPressed: () async {
                                    if (await _confirmDiscard() &&
                                        context.mounted) {
                                      context.pop();
                                    }
                                  },
                                  icon: const Icon(Icons.arrow_back),
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    widget.isEditing
                                        ? 'Edit Customer'
                                        : 'Add Customer',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ],
                            ),
                            const Divider(height: 24),
                            if (_error != null) ...[
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFEF2F2),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: const Color(0xFFFECACA),
                                  ),
                                ),
                                child: Text(
                                  _error!,
                                  style: const TextStyle(
                                    color: Color(0xFF991B1B),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                            ],
                            TextFormField(
                              controller: _nameCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Business / Customer Name *',
                              ),
                              validator: (v) => (v == null || v.trim().isEmpty)
                                  ? 'Customer name is required.'
                                  : null,
                            ),
                            const SizedBox(height: 12),
                            _ResponsivePair(
                              first: TextFormField(
                                controller: _contactCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Contact Person',
                                ),
                              ),
                              second: TextFormField(
                                controller: _phoneCtrl,
                                keyboardType: TextInputType.phone,
                                decoration: const InputDecoration(
                                  labelText: 'Mobile Number *',
                                ),
                                validator: Validators.validatePhone,
                              ),
                            ),
                            const SizedBox(height: 12),
                            _ResponsivePair(
                              first: TextFormField(
                                controller: _altPhoneCtrl,
                                keyboardType: TextInputType.phone,
                                decoration: const InputDecoration(
                                  labelText: 'Alternate Phone',
                                ),
                                validator: (v) => Validators.validatePhone(
                                  v,
                                  required: false,
                                ),
                              ),
                              second: TextFormField(
                                controller: _emailCtrl,
                                keyboardType: TextInputType.emailAddress,
                                decoration: const InputDecoration(
                                  labelText: 'Email',
                                ),
                                validator: Validators.validateEmail,
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _gstinCtrl,
                              textCapitalization: TextCapitalization.characters,
                              decoration: const InputDecoration(
                                labelText: 'GSTIN (optional)',
                                hintText: 'e.g. 08ABCDE1234F1Z5',
                              ),
                              validator: Validators.validateGstin,
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _addressCtrl,
                              maxLines: 2,
                              decoration: const InputDecoration(
                                labelText: 'Billing Address',
                              ),
                            ),
                            const SizedBox(height: 12),
                            _ResponsiveTriple(
                              first: TextFormField(
                                controller: _cityCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'City',
                                ),
                              ),
                              second: TextFormField(
                                controller: _stateCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'State',
                                ),
                              ),
                              third: TextFormField(
                                controller: _pinCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'PIN Code',
                                ),
                                validator: Validators.validatePinCode,
                              ),
                            ),
                            const SizedBox(height: 16),
                            const Divider(),
                            const SizedBox(height: 12),
                            Text(
                              'Credit Terms & Opening Balance',
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 8),
                            _ResponsivePair(
                              first: TextFormField(
                                controller: _creditLimitCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: const InputDecoration(
                                  labelText: 'Credit Limit (INR)',
                                ),
                                validator: (v) {
                                  if (v == null || v.trim().isEmpty) {
                                    return null;
                                  }
                                  try {
                                    final m = MoneyPaise.parse(v);
                                    if (m.paise < 0) {
                                      return 'Cannot be negative.';
                                    }
                                    return null;
                                  } on FormatException catch (e) {
                                    return e.message;
                                  }
                                },
                              ),
                              second: TextFormField(
                                controller: _paymentTermsCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Payment Terms (days)',
                                ),
                                validator: (v) {
                                  if (v == null || v.trim().isEmpty) {
                                    return null;
                                  }
                                  final parsed = int.tryParse(v.trim());
                                  if (parsed == null || parsed < 0) {
                                    return 'Enter 0 or positive whole days.';
                                  }
                                  return null;
                                },
                              ),
                            ),
                            const SizedBox(height: 12),
                            _ResponsivePair(
                              first:
                                  DropdownButtonFormField<OpeningBalanceType>(
                                    isExpanded: true,
                                    initialValue: _openingType,
                                    decoration: const InputDecoration(
                                      labelText: 'Opening Balance Type',
                                    ),
                                    items: [
                                      for (final t in OpeningBalanceType.values)
                                        DropdownMenuItem(
                                          value: t,
                                          child: Text(t.label),
                                        ),
                                    ],
                                    onChanged: (v) {
                                      if (v != null) {
                                        setState(() {
                                          _openingType = v;
                                          _dirty = true;
                                          if (v == OpeningBalanceType.zero) {
                                            _openingAmountCtrl.clear();
                                          }
                                        });
                                      }
                                    },
                                  ),
                              second: TextFormField(
                                controller: _openingAmountCtrl,
                                enabled:
                                    _openingType != OpeningBalanceType.zero,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: const InputDecoration(
                                  labelText: 'Opening Balance Amount (INR)',
                                ),
                                validator: (v) {
                                  if (_openingType == OpeningBalanceType.zero) {
                                    return null;
                                  }
                                  if (v == null || v.trim().isEmpty) {
                                    return 'Enter opening balance amount.';
                                  }
                                  try {
                                    final m = MoneyPaise.parse(v);
                                    if (m.paise <= 0) {
                                      return 'Enter an amount greater than 0.';
                                    }
                                    return null;
                                  } on FormatException catch (e) {
                                    return e.message;
                                  }
                                },
                              ),
                            ),
                            if (widget.isEditing) ...[
                              const SizedBox(height: 6),
                              const Text(
                                'Changing an opening balance appends a reversal and a new opening entry in the immutable customer ledger.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _notesCtrl,
                              maxLines: 2,
                              decoration: const InputDecoration(
                                labelText: 'Notes',
                              ),
                            ),
                            const SizedBox(height: 8),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Active Customer'),
                              value: _isActive,
                              onChanged: (v) => setState(() {
                                _isActive = v;
                                _dirty = true;
                              }),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                OutlinedButton(
                                  onPressed: _saving
                                      ? null
                                      : () async {
                                          if (await _confirmDiscard() &&
                                              context.mounted) {
                                            context.pop();
                                          }
                                        },
                                  child: const Text('Cancel'),
                                ),
                                const SizedBox(width: 12),
                                FilledButton.icon(
                                  onPressed: _saving ? null : _save,
                                  icon: _saving
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.save_outlined),
                                  label: Text(
                                    widget.isEditing
                                        ? 'Save Changes'
                                        : 'Create Customer',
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
    );
  }
}

class _ResponsivePair extends StatelessWidget {
  const _ResponsivePair({required this.first, required this.second});
  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 600;
    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: first),
          const SizedBox(width: 12),
          Expanded(child: second),
        ],
      );
    }
    return Column(children: [first, const SizedBox(height: 12), second]);
  }
}

class _ResponsiveTriple extends StatelessWidget {
  const _ResponsiveTriple({
    required this.first,
    required this.second,
    required this.third,
  });

  final Widget first;
  final Widget second;
  final Widget third;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 650;
    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: first),
          const SizedBox(width: 12),
          Expanded(child: second),
          const SizedBox(width: 12),
          Expanded(child: third),
        ],
      );
    }
    return Column(
      children: [
        first,
        const SizedBox(height: 12),
        second,
        const SizedBox(height: 12),
        third,
      ],
    );
  }
}
