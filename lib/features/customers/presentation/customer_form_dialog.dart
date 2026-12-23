import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/precision.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/business_enums.dart';
import '../../../shared/models/customer.dart';
import '../../../shared/repositories/customer_repository.dart';
import '../../business_setup/application/business_providers.dart';
import '../application/customer_providers.dart';

Future<Customer?> showCustomerFormDialog(
  BuildContext context, {
  Customer? existing,
}) {
  return showDialog<Customer>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _CustomerFormDialog(existing: existing),
  );
}

class _CustomerFormDialog extends ConsumerStatefulWidget {
  const _CustomerFormDialog({this.existing});

  final Customer? existing;

  @override
  ConsumerState<_CustomerFormDialog> createState() =>
      _CustomerFormDialogState();
}

class _CustomerFormDialogState extends ConsumerState<_CustomerFormDialog> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _codeCtrl;
  late final TextEditingController _businessNameCtrl;
  late final TextEditingController _contactCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _altPhoneCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _gstinCtrl;
  late final TextEditingController _billingCtrl;
  late final TextEditingController _shippingCtrl;
  late final TextEditingController _cityCtrl;
  late final TextEditingController _stateCtrl;
  late final TextEditingController _pinCtrl;
  late final TextEditingController _openingBalCtrl;
  late final TextEditingController _creditLimitCtrl;
  late final TextEditingController _termsCtrl;
  late final TextEditingController _notesCtrl;

  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final c = widget.existing;
    _codeCtrl = TextEditingController(text: c?.customerCode ?? '');
    _businessNameCtrl = TextEditingController(text: c?.businessName ?? '');
    _contactCtrl = TextEditingController(text: c?.contactPerson ?? '');
    _phoneCtrl = TextEditingController(text: c?.phone ?? '');
    _altPhoneCtrl = TextEditingController(text: c?.altPhone ?? '');
    _emailCtrl = TextEditingController(text: c?.email ?? '');
    _gstinCtrl = TextEditingController(text: c?.gstin ?? '');
    _billingCtrl = TextEditingController(text: c?.billingAddress ?? '');
    _shippingCtrl = TextEditingController(text: c?.shippingAddress ?? '');
    _cityCtrl = TextEditingController(text: c?.city ?? '');
    _stateCtrl = TextEditingController(text: c?.state ?? '');
    _pinCtrl = TextEditingController(text: c?.pinCode ?? '');
    _openingBalCtrl = TextEditingController(
      text: c == null
          ? '0'
          : Money.fromPaise(c.openingBalancePaise).toRupeesDecimal().toString(),
    );
    _creditLimitCtrl = TextEditingController(
      text: c?.creditLimitPaise == null
          ? ''
          : Money.fromPaise(c!.creditLimitPaise!).toRupeesDecimal().toString(),
    );
    _termsCtrl = TextEditingController(
      text: (c?.paymentTermsDays ?? 0).toString(),
    );
    _notesCtrl = TextEditingController(text: c?.notes ?? '');
  }

  @override
  void dispose() {
    for (final c in [
      _codeCtrl,
      _businessNameCtrl,
      _contactCtrl,
      _phoneCtrl,
      _altPhoneCtrl,
      _emailCtrl,
      _gstinCtrl,
      _billingCtrl,
      _shippingCtrl,
      _cityCtrl,
      _stateCtrl,
      _pinCtrl,
      _openingBalCtrl,
      _creditLimitCtrl,
      _termsCtrl,
      _notesCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final businessId = ref.read(activeBusinessIdProvider).value;
    if (businessId == null) return;

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      final repo = ref.read(customerRepositoryProvider);
      final businessRepo = ref.read(businessRepositoryProvider);
      final owner = await businessRepo.getLocalOwnerProfile();
      final settings = await businessRepo.getSettings(businessId);
      final rounding = settings?.roundingPolicy ?? RoundingPolicy.halfUp;

      final openingPaise = _openingBalCtrl.text.trim().isEmpty
          ? 0
          : Money.fromRupeesString(
              _openingBalCtrl.text,
              policy: rounding,
            ).paise;

      final creditLimitText = _creditLimitCtrl.text.trim();
      final creditLimitPaise = creditLimitText.isEmpty
          ? null
          : Money.fromRupeesString(creditLimitText, policy: rounding).paise;

      final termsDays = _termsCtrl.text.trim().isEmpty
          ? 0
          : int.parse(_termsCtrl.text.trim());

      Customer saved;
      if (widget.existing == null) {
        saved = await repo.createCustomer(
          CustomerInput(
            businessId: businessId,
            customerCode: _codeCtrl.text,
            businessName: _businessNameCtrl.text,
            contactPerson: _contactCtrl.text,
            phone: _phoneCtrl.text,
            altPhone: _altPhoneCtrl.text,
            email: _emailCtrl.text,
            gstin: _gstinCtrl.text,
            billingAddress: _billingCtrl.text,
            shippingAddress: _shippingCtrl.text,
            city: _cityCtrl.text,
            state: _stateCtrl.text,
            pinCode: _pinCtrl.text,
            openingBalancePaise: openingPaise,
            creditLimitPaise: creditLimitPaise,
            paymentTermsDays: termsDays,
            notes: _notesCtrl.text,
          ),
          actorProfileId: owner?.id,
        );
      } else {
        final existing = widget.existing!;
        saved = await repo.updateCustomer(
          existing.copyWith(
            customerCode: _nullIfEmpty(_codeCtrl),
            businessName: _businessNameCtrl.text.trim(),
            contactPerson: _nullIfEmpty(_contactCtrl),
            phone: _nullIfEmpty(_phoneCtrl),
            altPhone: _nullIfEmpty(_altPhoneCtrl),
            email: _nullIfEmpty(_emailCtrl),
            gstin: _nullIfEmpty(_gstinCtrl)?.toUpperCase(),
            billingAddress: _nullIfEmpty(_billingCtrl),
            shippingAddress: _nullIfEmpty(_shippingCtrl),
            city: _nullIfEmpty(_cityCtrl),
            state: _nullIfEmpty(_stateCtrl),
            pinCode: _nullIfEmpty(_pinCtrl),
            openingBalancePaise: openingPaise,
            creditLimitPaise: creditLimitPaise,
            clearCreditLimit: creditLimitPaise == null,
            paymentTermsDays: termsDays,
            notes: _nullIfEmpty(_notesCtrl),
          ),
          actorProfileId: owner?.id,
        );
      }

      ref.invalidate(customersListProvider);
      ref.invalidate(customerDetailProvider(saved.id));
      ref.invalidate(syncHealthProvider);
      ref.invalidate(auditLogCountProvider);

      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Failed to save customer: $e');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  String? _nullIfEmpty(TextEditingController c) {
    final v = c.text.trim();
    return v.isEmpty ? null : v;
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existing != null;
    return AlertDialog(
      title: Text(isEditing ? 'Edit Customer' : 'Add Wholesale Customer'),
      content: SizedBox(
        width: 680,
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
                      width: 220,
                      child: TextFormField(
                        controller: _codeCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Customer Code (optional)',
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 420,
                      child: TextFormField(
                        controller: _businessNameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Customer / Business Name *',
                        ),
                        validator: (v) => AppValidators.requiredText(
                          v,
                          fieldName: 'Customer name',
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 210,
                      child: TextFormField(
                        controller: _contactCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Contact Person',
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 205,
                      child: TextFormField(
                        controller: _phoneCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Mobile / Phone',
                        ),
                        keyboardType: TextInputType.phone,
                        validator: AppValidators.optionalPhone,
                      ),
                    ),
                    SizedBox(
                      width: 205,
                      child: TextFormField(
                        controller: _altPhoneCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Alternate Phone',
                        ),
                        keyboardType: TextInputType.phone,
                        validator: AppValidators.optionalPhone,
                      ),
                    ),
                    SizedBox(
                      width: 315,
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
                      width: 315,
                      child: TextFormField(
                        controller: _gstinCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'GSTIN (optional)',
                        ),
                        validator: AppValidators.optionalGstin,
                      ),
                    ),
                    SizedBox(
                      width: 210,
                      child: TextFormField(
                        controller: _cityCtrl,
                        decoration: const InputDecoration(labelText: 'City'),
                      ),
                    ),
                    SizedBox(
                      width: 210,
                      child: TextFormField(
                        controller: _stateCtrl,
                        decoration: const InputDecoration(labelText: 'State'),
                      ),
                    ),
                    SizedBox(
                      width: 200,
                      child: TextFormField(
                        controller: _pinCtrl,
                        decoration: const InputDecoration(
                          labelText: 'PIN Code',
                        ),
                        keyboardType: TextInputType.number,
                        validator: AppValidators.optionalPinCode,
                      ),
                    ),
                    SizedBox(
                      width: 210,
                      child: TextFormField(
                        controller: _openingBalCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Opening Balance (₹)',
                          helperText: '+ owes us, − advance',
                        ),
                        validator: (v) => AppValidators.optionalSignedAmount(
                          v,
                          fieldName: 'Opening balance',
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 210,
                      child: TextFormField(
                        controller: _creditLimitCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Credit Limit (₹, optional)',
                        ),
                        validator: (v) =>
                            AppValidators.optionalNonNegativeAmount(
                              v,
                              fieldName: 'Credit limit',
                            ),
                      ),
                    ),
                    SizedBox(
                      width: 200,
                      child: TextFormField(
                        controller: _termsCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Payment Terms (days)',
                        ),
                        keyboardType: TextInputType.number,
                        validator: (v) => AppValidators.nonNegativeInt(
                          v,
                          fieldName: 'Payment terms',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _billingCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Billing Address',
                  ),
                  maxLines: 2,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _shippingCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Shipping Address (records only)',
                    helperText:
                        'Stored for invoice/records — no delivery tracking.',
                  ),
                  maxLines: 2,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _notesCtrl,
                  decoration: const InputDecoration(labelText: 'Notes'),
                  maxLines: 2,
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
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
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _isSaving ? null : _submit,
          icon: const Icon(Icons.save_outlined, size: 18),
          label: Text(isEditing ? 'Update' : 'Save Customer'),
        ),
      ],
    );
  }
}
