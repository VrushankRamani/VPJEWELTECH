import 'dart:convert';

import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/repositories/sqlite_audit_repository.dart';
import '../../../core/database/repositories/sqlite_sequence_repository.dart';
import '../../../core/security/roles.dart';
import '../../../core/sync/sync_outbox_helper.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/models/business_models.dart';
import '../../../shared/models/precision_values.dart';
import '../../orders/domain/order_models.dart';
import '../../products/domain/product_models.dart';
import '../domain/amount_in_words.dart';
import '../domain/billing_models.dart';
import '../domain/billing_repository.dart';
import '../domain/invoice_calculator.dart';

/// Shared helper: returns current Indian fiscal year code (`2627` for Apr 2026–Mar 2027).
String _fiscalYearCode(DateTime date) {
  final startYear = date.month >= 4 ? date.year : date.year - 1;
  final endYear = startYear + 1;
  final s = (startYear % 100).toString().padLeft(2, '0');
  final e = (endYear % 100).toString().padLeft(2, '0');
  return '$s$e';
}

/// Shared transactional helper to refresh an invoice's payment status
/// (`finalized` / `partially_paid` / `paid` / `overdue`) from effective
/// allocations and credit notes without ever touching snapshot columns.
Future<void> recalculateInvoiceStatusInTransaction(
  DatabaseExecutor txn, {
  required String businessId,
  required String invoiceId,
}) async {
  final invRows = await txn.query(
    'invoices',
    columns: ['id', 'status', 'grand_total_paise', 'due_date'],
    where: 'business_id = ? AND id = ?',
    whereArgs: [businessId, invoiceId],
    limit: 1,
  );
  if (invRows.isEmpty) return;
  final inv = invRows.first;
  final status = InvoiceStatus.fromDbValue(inv['status'] as String?);
  if (status == InvoiceStatus.draft || status == InvoiceStatus.cancelled) {
    return;
  }

  final grandTotal = (inv['grand_total_paise'] as int?) ?? 0;
  final dueDateStr = inv['due_date'] as String?;

  final allocRows = await txn.rawQuery(
    '''
    SELECT COALESCE(SUM(CASE WHEN is_reversal = 0 THEN amount_paise ELSE -amount_paise END), 0) AS paid
    FROM payment_allocations
    WHERE business_id = ? AND invoice_id = ?
    ''',
    [businessId, invoiceId],
  );
  final paid = (allocRows.first['paid'] as int?) ?? 0;

  final cnRows = await txn.rawQuery(
    '''
    SELECT COALESCE(SUM(total_amount_paise), 0) AS credited
    FROM credit_notes
    WHERE business_id = ? AND invoice_id = ?
    ''',
    [businessId, invoiceId],
  );
  final credited = (cnRows.first['credited'] as int?) ?? 0;

  final balanceDue = grandTotal - paid - credited;
  final now = DateTime.now().toUtc();
  final dueDate = dueDateStr == null ? null : DateTime.tryParse(dueDateStr);
  final isOverdue =
      balanceDue > 0 &&
      dueDate != null &&
      DateTime(
        now.year,
        now.month,
        now.day,
      ).isAfter(DateTime(dueDate.year, dueDate.month, dueDate.day));

  final InvoiceStatus nextStatus;
  if (balanceDue <= 0) {
    nextStatus = InvoiceStatus.paid;
  } else if (isOverdue) {
    nextStatus = InvoiceStatus.overdue;
  } else if (paid > 0 || credited > 0) {
    nextStatus = InvoiceStatus.partiallyPaid;
  } else {
    nextStatus = InvoiceStatus.finalized;
  }

  if (nextStatus != status) {
    await txn.update(
      'invoices',
      {
        'status': nextStatus.dbValue,
        'updated_at': now.toIso8601String(),
        'sync_status': 'pending',
      },
      where: 'business_id = ? AND id = ?',
      whereArgs: [businessId, invoiceId],
    );
  }
}

final class SqliteBillingRepository implements BillingRepository {
  SqliteBillingRepository(this._db, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final Database _db;
  final Uuid _uuid;

  @override
  Future<BillingDashboardSummary> getSummary(String businessId) async {
    await refreshInvoiceStatuses(businessId);
    final invoices = await listInvoices(businessId: businessId);
    final todayPrefix = DateTime.now().toUtc().toIso8601String().substring(
      0,
      10,
    );

    var totalInvoices = 0;
    var todayInvoices = 0;
    var draftInvoices = 0;
    var overdueInvoices = 0;
    var totalInvoicedPaise = 0;
    var totalCollectedPaise = 0;
    var outstandingPaise = 0;

    for (final inv in invoices) {
      totalInvoices += 1;
      if (inv.invoiceDate.startsWith(todayPrefix)) todayInvoices += 1;
      if (inv.status == InvoiceStatus.draft) {
        draftInvoices += 1;
        continue;
      }
      if (inv.status == InvoiceStatus.cancelled) continue;
      if (inv.status == InvoiceStatus.overdue) overdueInvoices += 1;

      totalInvoicedPaise += inv.grandTotalPaise;
      totalCollectedPaise += inv.paidAmountPaise;
      outstandingPaise += inv.balanceDuePaise;
    }

    return BillingDashboardSummary(
      totalInvoices: totalInvoices,
      todayInvoices: todayInvoices,
      draftInvoices: draftInvoices,
      overdueInvoices: overdueInvoices,
      totalInvoicedPaise: totalInvoicedPaise,
      totalCollectedPaise: totalCollectedPaise,
      outstandingPaise: outstandingPaise,
    );
  }

  @override
  Future<List<InvoiceRecord>> listInvoices({
    required String businessId,
    String searchQuery = '',
    InvoiceType? typeFilter,
    InvoiceStatus? statusFilter,
    String? customerId,
    DateTime? fromDate,
    DateTime? toDate,
  }) async {
    final whereClauses = <String>['i.business_id = ?'];
    final args = <Object?>[businessId];

    if (typeFilter != null) {
      whereClauses.add('i.invoice_type = ?');
      args.add(typeFilter.dbValue);
    }
    if (statusFilter != null) {
      whereClauses.add('i.status = ?');
      args.add(statusFilter.dbValue);
    }
    if (customerId != null && customerId.isNotEmpty) {
      whereClauses.add('i.customer_id = ?');
      args.add(customerId);
    }
    if (fromDate != null) {
      whereClauses.add('i.invoice_date >= ?');
      args.add(fromDate.toUtc().toIso8601String());
    }
    if (toDate != null) {
      whereClauses.add('i.invoice_date <= ?');
      args.add(toDate.toUtc().toIso8601String());
    }
    final q = searchQuery.trim();
    if (q.isNotEmpty) {
      final like = '%${q.toLowerCase()}%';
      whereClauses.add(
        '(LOWER(i.invoice_number) LIKE ? OR LOWER(i.customer_name_snapshot) LIKE ?)',
      );
      args.addAll([like, like]);
    }

    final rows = await _db.rawQuery('''
      SELECT
        i.*,
        COALESCE((
          SELECT SUM(CASE WHEN pa.is_reversal = 0 THEN pa.amount_paise ELSE -pa.amount_paise END)
          FROM payment_allocations pa
          WHERE pa.business_id = i.business_id AND pa.invoice_id = i.id
        ), 0) AS paid_amount_paise,
        COALESCE((
          SELECT SUM(cn.total_amount_paise)
          FROM credit_notes cn
          WHERE cn.business_id = i.business_id AND cn.invoice_id = i.id
        ), 0) AS credit_note_amount_paise
      FROM invoices i
      WHERE ${whereClauses.join(' AND ')}
      ORDER BY i.invoice_date DESC, i.created_at DESC
      ''', args);

    return rows
        .map(
          (r) => InvoiceRecord.fromMap(
            r,
            paidAmountPaise: (r['paid_amount_paise'] as int?) ?? 0,
            creditNoteAmountPaise: (r['credit_note_amount_paise'] as int?) ?? 0,
          ),
        )
        .toList();
  }

  @override
  Future<InvoiceRecord?> getInvoiceById({
    required String businessId,
    required String invoiceId,
  }) async {
    final rows = await _db.rawQuery(
      '''
      SELECT
        i.*,
        COALESCE((
          SELECT SUM(CASE WHEN pa.is_reversal = 0 THEN pa.amount_paise ELSE -pa.amount_paise END)
          FROM payment_allocations pa
          WHERE pa.business_id = i.business_id AND pa.invoice_id = i.id
        ), 0) AS paid_amount_paise,
        COALESCE((
          SELECT SUM(cn.total_amount_paise)
          FROM credit_notes cn
          WHERE cn.business_id = i.business_id AND cn.invoice_id = i.id
        ), 0) AS credit_note_amount_paise
      FROM invoices i
      WHERE i.business_id = ? AND i.id = ?
      LIMIT 1
      ''',
      [businessId, invoiceId],
    );
    if (rows.isEmpty) return null;

    final itemRows = await _db.query(
      'invoice_items',
      where: 'business_id = ? AND invoice_id = ?',
      whereArgs: [businessId, invoiceId],
      orderBy: 'created_at ASC, id ASC',
    );
    final items = itemRows.map(InvoiceItemRecord.fromMap).toList();

    final cnRows = await _db.query(
      'credit_notes',
      where: 'business_id = ? AND invoice_id = ?',
      whereArgs: [businessId, invoiceId],
      orderBy: 'credit_date DESC, created_at DESC',
    );
    final creditNotes = <CreditNoteRecord>[];
    for (final cnRow in cnRows) {
      final cnId = cnRow['id']! as String;
      final cnItemRows = await _db.query(
        'credit_note_items',
        where: 'business_id = ? AND credit_note_id = ?',
        whereArgs: [businessId, cnId],
      );
      creditNotes.add(
        CreditNoteRecord.fromMap(
          cnRow,
          items: cnItemRows.map(CreditNoteItemRecord.fromMap).toList(),
        ),
      );
    }

    return InvoiceRecord.fromMap(
      rows.first,
      paidAmountPaise: (rows.first['paid_amount_paise'] as int?) ?? 0,
      creditNoteAmountPaise:
          (rows.first['credit_note_amount_paise'] as int?) ?? 0,
      items: items,
      creditNotes: creditNotes,
    );
  }

  @override
  Future<List<OrderItemEligibility>> getOrderEligibility({
    required String businessId,
    required String orderId,
  }) async {
    final rows = await _db.rawQuery(
      '''
      SELECT
        oi.*,
        p.hsn_code,
        p.default_making_charge_basis,
        p.default_making_charge_paise,
        p.default_wastage_pct_x10000,
        p.gst_rate_pct_x10000,
        COALESCE((
          SELECT SUM(ii.quantity)
          FROM invoice_items ii
          INNER JOIN invoices i
            ON i.business_id = ii.business_id AND i.id = ii.invoice_id
          WHERE ii.business_id = oi.business_id
            AND ii.order_item_id = oi.id
            AND i.status != 'cancelled'
        ), 0) AS billed_qty,
        COALESCE((
          SELECT SUM(ii.gross_weight_mg)
          FROM invoice_items ii
          INNER JOIN invoices i
            ON i.business_id = ii.business_id AND i.id = ii.invoice_id
          WHERE ii.business_id = oi.business_id
            AND ii.order_item_id = oi.id
            AND i.status != 'cancelled'
        ), 0) AS billed_weight_mg,
        COALESCE((
          SELECT SUM(pk.packed_qty)
          FROM packing_records pk
          WHERE pk.business_id = oi.business_id
            AND pk.order_id = oi.order_id
            AND pk.product_id = oi.product_id
            AND pk.status = 'completed'
        ), 0) AS packed_qty
      FROM order_items oi
      LEFT JOIN products p
        ON p.business_id = oi.business_id AND p.id = oi.product_id
      WHERE oi.business_id = ? AND oi.order_id = ?
      ORDER BY oi.created_at ASC, oi.id ASC
      ''',
      [businessId, orderId],
    );

    return rows.map((r) {
      return OrderItemEligibility(
        orderItemId: r['id']! as String,
        productId: r['product_id']! as String,
        productName: r['product_name_snapshot']! as String,
        sku: r['sku_snapshot']! as String,
        hsnCode: r['hsn_code'] as String?,
        orderedQty: (r['quantity'] as int?) ?? 0,
        billedQty: (r['billed_qty'] as int?) ?? 0,
        orderedWeightMg: (r['gross_weight_mg'] as int?) ?? 0,
        billedWeightMg: (r['billed_weight_mg'] as int?) ?? 0,
        packedQty: (r['packed_qty'] as int?) ?? 0,
        touchX100: r['touch_x100'] as int?,
        pricingBasis: ProductRateBasis.fromDbValue(
          r['pricing_basis'] as String?,
        ),
        lockedRateMicroInrPerG:
            (r['applied_rate_micro_inr_per_g'] as int?) ?? 0,
        unitPricePaise: r['unit_price_paise'] as int?,
        defaultMakingChargeBasis:
            r['default_making_charge_basis'] as String? ?? 'none',
        defaultMakingChargePaise:
            (r['default_making_charge_paise'] as int?) ?? 0,
        defaultWastagePctX10000: (r['default_wastage_pct_x10000'] as int?) ?? 0,
        defaultGstRatePctX10000: (r['gst_rate_pct_x10000'] as int?) ?? 0,
      );
    }).toList();
  }

  @override
  Future<InvoiceRecord> createDraftInvoice({
    required String businessId,
    required CreateInvoiceInput input,
    required BusinessRole actorRole,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (input.lines.isEmpty) {
      throw ArgumentError('Add at least one invoice line.');
    }

    final invoiceId = _uuid.v4();
    final draftNumber = 'DRAFT-${invoiceId.substring(0, 8).toUpperCase()}';
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.transaction((txn) async {
      // Load business & settings snapshots
      final bizRows = await txn.query(
        'businesses',
        where: 'id = ?',
        whereArgs: [businessId],
        limit: 1,
      );
      final setRows = await txn.query(
        'business_settings',
        where: 'business_id = ?',
        whereArgs: [businessId],
        limit: 1,
      );
      if (bizRows.isEmpty || setRows.isEmpty) {
        throw StateError('Business settings not found.');
      }
      final biz = bizRows.first;
      final settings = setRows.first;

      // GST safety guard: require business GSTIN for GST Tax Invoice.
      final bizGstin = Validators.nullIfBlank(biz['gstin'] as String?);
      if (input.invoiceType == InvoiceType.gst && bizGstin == null) {
        throw StateError(
          'Add your Business GSTIN in Settings before creating a GST Tax Invoice.',
        );
      }
      if (input.invoiceType == InvoiceType.gst &&
          input.taxMode == TaxMode.none) {
        throw ArgumentError(
          'Select CGST+SGST or IGST tax mode for a GST Tax Invoice.',
        );
      }

      // Load order & enforce confirmed status + business isolation.
      final orderRows = await txn.query(
        'orders',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, input.orderId],
        limit: 1,
      );
      if (orderRows.isEmpty) {
        throw ArgumentError('Order not found in active business.');
      }
      final order = orderRows.first;
      final orderStatus = OrderStatus.fromDbValue(order['status'] as String?);
      if (orderStatus != OrderStatus.confirmed) {
        throw StateError('Only confirmed wholesale orders can be invoiced.');
      }

      final customerId = order['customer_id']! as String;
      final custRows = await txn.query(
        'customers',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, customerId],
        limit: 1,
      );
      if (custRows.isEmpty) {
        throw ArgumentError('Customer not found in active business.');
      }
      final cust = custRows.first;

      final roundingMode = RoundingMode.fromDbValue(
        settings['rounding_mode'] as String?,
      );
      final totalRounding =
          settings['invoice_total_rounding'] as String? ?? 'none';
      final requirePacking =
          (settings['require_packing_before_billing'] as int? ?? 0) == 1;
      final effectiveTaxMode = input.invoiceType == InvoiceType.nonGst
          ? TaxMode.none
          : input.taxMode;

      final calculatedLines =
          <({int qty, int grossMg, CalculatedInvoiceLine calc})>[];
      final itemPayloads = <Map<String, Object?>>[];
      final overrideAudits = <Map<String, Object?>>[];

      for (final line in input.lines) {
        // Load product snapshot
        final prodRows = await txn.query(
          'products',
          where: 'business_id = ? AND id = ?',
          whereArgs: [businessId, line.productId],
          limit: 1,
        );
        if (prodRows.isEmpty) {
          throw ArgumentError('Product not found in active business.');
        }
        final prod = prodRows.first;

        // Validate against source order item to prevent overbilling / double billing.
        var lockedRateMicro = 0;
        var baseRatePaisePerKg =
            (order['applied_base_rate_paise_per_kg'] as int?) ?? 0;
        var markupPctX10000 = (order['applied_markup_pct_x10000'] as int?) ?? 0;
        var effectiveUnitPrice = line.unitPricePaise;

        if (line.orderItemId != null) {
          final oiRows = await txn.query(
            'order_items',
            where: 'business_id = ? AND order_id = ? AND id = ?',
            whereArgs: [businessId, input.orderId, line.orderItemId],
            limit: 1,
          );
          if (oiRows.isEmpty) {
            throw ArgumentError('Order line not found on selected order.');
          }
          final oi = oiRows.first;
          final orderedQty = (oi['quantity'] as int?) ?? 0;
          final orderedWeight = (oi['gross_weight_mg'] as int?) ?? 0;
          lockedRateMicro = (oi['applied_rate_micro_inr_per_g'] as int?) ?? 0;
          effectiveUnitPrice ??= oi['unit_price_paise'] as int?;

          final billedRows = await txn.rawQuery(
            '''
            SELECT
              COALESCE(SUM(ii.quantity), 0) AS billed_qty,
              COALESCE(SUM(ii.gross_weight_mg), 0) AS billed_weight
            FROM invoice_items ii
            INNER JOIN invoices i
              ON i.business_id = ii.business_id AND i.id = ii.invoice_id
            WHERE ii.business_id = ?
              AND ii.order_item_id = ?
              AND i.status != 'cancelled'
            ''',
            [businessId, line.orderItemId],
          );
          final alreadyQty = (billedRows.first['billed_qty'] as int?) ?? 0;
          final alreadyWeight =
              (billedRows.first['billed_weight'] as int?) ?? 0;

          if (line.quantity > orderedQty - alreadyQty) {
            throw StateError(
              'Cannot overbill quantity for ${prod['name']}: only ${orderedQty - alreadyQty} pc(s) remaining unbilled.',
            );
          }
          if (line.grossWeightMg > orderedWeight - alreadyWeight) {
            throw StateError(
              'Cannot overbill weight for ${prod['name']}: only ${WeightMg(orderedWeight - alreadyWeight).formatGrams(trimTrailingZeros: true)} remaining unbilled.',
            );
          }

          if (requirePacking) {
            final pkRows = await txn.rawQuery(
              '''
              SELECT COALESCE(SUM(packed_qty), 0) AS packed_qty
              FROM packing_records
              WHERE business_id = ? AND order_id = ? AND product_id = ? AND status = 'completed'
              ''',
              [businessId, input.orderId, line.productId],
            );
            final packedQty = (pkRows.first['packed_qty'] as int?) ?? 0;
            if (alreadyQty + line.quantity > packedQty) {
              throw StateError(
                'Business policy requires completed packing before billing (${prod['name']}: $packedQty packed).',
              );
            }
          }
        } else {
          lockedRateMicro =
              (order['applied_selling_rate_micro_inr_per_g'] as int?) ?? 0;
        }

        // Handle optional manual price override with mandatory reason + audit log.
        final isOverride =
            line.overrideRateMicroInrPerG != null &&
            line.overrideRateMicroInrPerG != lockedRateMicro;
        final appliedRateMicro = isOverride
            ? line.overrideRateMicroInrPerG!
            : lockedRateMicro;
        if (isOverride) {
          if (line.overrideReason == null ||
              line.overrideReason!.trim().isEmpty) {
            throw ArgumentError(
              'A reason is required for manual invoice rate override.',
            );
          }
          if (!actorRole.canOverrideNegativeStock &&
              actorRole != BusinessRole.manager) {
            throw StateError(
              'Only owner or manager can override locked invoice pricing.',
            );
          }
          overrideAudits.add({
            'product': prod['name'],
            'original_rate_micro_inr_per_g': lockedRateMicro,
            'override_rate_micro_inr_per_g': appliedRateMicro,
            'reason': line.overrideReason!.trim(),
          });
        }

        final calc = InvoiceCalculator.calculateLine(
          quantity: line.quantity,
          grossWeightMg: line.grossWeightMg,
          touchX100: line.touchX100,
          pricingBasis: line.pricingBasis,
          appliedRateMicroInrPerG: appliedRateMicro,
          unitPricePaise: effectiveUnitPrice,
          makingChargeBasis: line.makingChargeBasis,
          makingChargeRatePaise: line.makingChargeRatePaise,
          wastagePctX10000: line.wastagePctX10000,
          discountPaise: line.discountPaise,
          invoiceType: input.invoiceType,
          taxMode: effectiveTaxMode,
          gstRatePctX10000: line.gstRatePctX10000,
          rounding: roundingMode,
        );
        calculatedLines.add((
          qty: line.quantity,
          grossMg: line.grossWeightMg,
          calc: calc,
        ));

        itemPayloads.add({
          'id': _uuid.v4(),
          'business_id': businessId,
          'invoice_id': invoiceId,
          'order_item_id': line.orderItemId,
          'product_id': line.productId,
          'product_name_snapshot': prod['name']! as String,
          'sku_snapshot': prod['sku']! as String,
          'hsn_code_snapshot': prod['hsn_code'] as String?,
          'description': Validators.nullIfBlank(line.description),
          'quantity': line.quantity,
          'gross_weight_mg': line.grossWeightMg,
          'touch_x100': line.touchX100,
          'fine_weight_mg': calc.fineWeightMg,
          'pricing_basis': line.pricingBasis.dbValue,
          'locked_base_rate_paise_per_kg': baseRatePaisePerKg,
          'markup_pct_x10000': markupPctX10000,
          'original_rate_micro_inr_per_g': lockedRateMicro,
          'applied_rate_micro_inr_per_g': appliedRateMicro,
          'unit_price_paise': effectiveUnitPrice,
          'is_manual_price_override': isOverride ? 1 : 0,
          'override_reason': isOverride ? line.overrideReason!.trim() : null,
          'silver_value_paise': calc.silverValuePaise,
          'making_charge_basis': line.makingChargeBasis,
          'making_charge_rate_paise': line.makingChargeRatePaise,
          'making_charge_paise': calc.makingChargePaise,
          'wastage_pct_x10000': line.wastagePctX10000,
          'wastage_value_paise': calc.wastageValuePaise,
          'discount_paise': calc.discountPaise,
          'taxable_value_paise': calc.taxableValuePaise,
          'gst_rate_pct_x10000': input.invoiceType == InvoiceType.gst
              ? line.gstRatePctX10000
              : 0,
          'cgst_paise': calc.cgstPaise,
          'sgst_paise': calc.sgstPaise,
          'igst_paise': calc.igstPaise,
          'line_total_paise': calc.lineTotalPaise,
          'created_at': now,
          'updated_at': now,
          'sync_status': 'pending',
        });
      }

      final totals = InvoiceCalculator.calculateTotals(
        lines: calculatedLines,
        invoiceTotalRounding: totalRounding,
        rounding: roundingMode,
      );
      final invoiceDateUtc = input.invoiceDate.toUtc();
      final dueDateUtc = invoiceDateUtc.add(
        Duration(days: input.paymentTermsDays < 0 ? 0 : input.paymentTermsDays),
      );
      final words = formatInrInWords(totals.grandTotalPaise);

      final bizAddress = [
        biz['address'],
        biz['city'],
        biz['state'],
        biz['pin_code'],
      ].whereType<String>().where((s) => s.trim().isNotEmpty).join(', ');
      final custAddress = [
        cust['billing_address'],
        cust['city'],
        cust['state'],
        cust['pin_code'],
      ].whereType<String>().where((s) => s.trim().isNotEmpty).join(', ');

      final invoicePayload = <String, Object?>{
        'id': invoiceId,
        'business_id': businessId,
        'invoice_number': draftNumber,
        'order_id': input.orderId,
        'order_number_snapshot': order['order_number'] as String?,
        'customer_id': customerId,
        'invoice_type': input.invoiceType.dbValue,
        'status': InvoiceStatus.draft.dbValue,
        'tax_mode': effectiveTaxMode.dbValue,
        'place_of_supply': Validators.nullIfBlank(
          input.placeOfSupply ?? cust['state'] as String?,
        ),
        'invoice_date': invoiceDateUtc.toIso8601String(),
        'due_date': dueDateUtc.toIso8601String(),
        'payment_terms_days': input.paymentTermsDays,
        'business_name_snapshot':
            Validators.nullIfBlank(biz['legal_name'] as String?) ??
            (biz['name']! as String),
        'business_gstin_snapshot': bizGstin,
        'business_address_snapshot': bizAddress.isEmpty ? null : bizAddress,
        'customer_name_snapshot': cust['name']! as String,
        'customer_gstin_snapshot': cust['gstin'] as String?,
        'customer_address_snapshot': custAddress.isEmpty ? null : custAddress,
        'customer_state_snapshot': cust['state'] as String?,
        'rounding_mode': roundingMode.dbValue,
        'invoice_total_rounding': totalRounding,
        'total_quantity': totals.totalQuantity,
        'total_gross_weight_mg': totals.totalGrossWeightMg,
        'total_fine_weight_mg': totals.totalFineWeightMg,
        'silver_subtotal_paise': totals.silverSubtotalPaise,
        'making_charges_total_paise': totals.makingChargesTotalPaise,
        'wastage_total_paise': totals.wastageTotalPaise,
        'discount_total_paise': totals.discountTotalPaise,
        'taxable_total_paise': totals.taxableTotalPaise,
        'cgst_total_paise': totals.cgstTotalPaise,
        'sgst_total_paise': totals.sgstTotalPaise,
        'igst_total_paise': totals.igstTotalPaise,
        'tax_total_paise': totals.taxTotalPaise,
        'round_off_paise': totals.roundOffPaise,
        'grand_total_paise': totals.grandTotalPaise,
        'amount_in_words': words,
        'terms_and_conditions': Validators.nullIfBlank(
          input.termsAndConditions ??
              settings['invoice_footer_terms'] as String?,
        ),
        'notes': Validators.nullIfBlank(input.notes),
        'created_at': now,
        'updated_at': now,
        'created_by': actorProfileId,
        'updated_by': actorProfileId,
        'row_version': 1,
        'sync_status': 'pending',
      };

      await txn.insert('invoices', invoicePayload);
      for (final ip in itemPayloads) {
        await txn.insert('invoice_items', ip);
      }

      for (final ov in overrideAudits) {
        await insertAuditLog(
          txn,
          uuid: _uuid,
          businessId: businessId,
          actorProfileId: actorProfileId,
          deviceId: deviceId,
          action: 'invoice.manual_price_override',
          entityType: 'invoices',
          entityId: invoiceId,
          after: ov,
          reason: ov['reason'] as String?,
        );
      }

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'invoice.draft_created',
        entityType: 'invoices',
        entityId: invoiceId,
        after: {
          'order_id': input.orderId,
          'invoice_type': input.invoiceType.dbValue,
          'grand_total_paise': totals.grandTotalPaise,
        },
      );
    });

    final created = await getInvoiceById(
      businessId: businessId,
      invoiceId: invoiceId,
    );
    return created!;
  }

  @override
  Future<InvoiceRecord> finalizeInvoice({
    required String businessId,
    required String invoiceId,
    required String deviceCode,
    required String invoicePrefix,
    required bool includeFiscalYear,
    String? actorProfileId,
    String? deviceId,
  }) async {
    final now = DateTime.now().toUtc();
    final nowIso = now.toIso8601String();

    await _db.transaction((txn) async {
      final invRows = await txn.query(
        'invoices',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, invoiceId],
        limit: 1,
      );
      if (invRows.isEmpty) {
        throw ArgumentError('Invoice not found in active business.');
      }
      final inv = invRows.first;
      final status = InvoiceStatus.fromDbValue(inv['status'] as String?);
      if (status != InvoiceStatus.draft) {
        throw StateError('Invoice is already finalized or cancelled.');
      }

      final itemRows = await txn.query(
        'invoice_items',
        where: 'business_id = ? AND invoice_id = ?',
        whereArgs: [businessId, invoiceId],
      );
      if (itemRows.isEmpty) {
        throw StateError('Cannot finalize an invoice without line items.');
      }

      // Allocate sequential invoice number INSIDE the same transaction.
      final invDate = DateTime.tryParse(inv['invoice_date']! as String) ?? now;
      final fy = includeFiscalYear ? _fiscalYearCode(invDate) : '';
      final prefix = invoicePrefix.trim().isEmpty
          ? 'INV'
          : invoicePrefix.trim().toUpperCase();
      final invoiceNumber = await allocateDocumentNumberInTransaction(
        txn,
        businessId: businessId,
        docType: DocumentType.invoice,
        deviceCode: deviceCode,
        fiscalYear: fy,
        prefixOverride: prefix,
        uuid: _uuid,
      );

      // Post append-only invoice debit to ledger_entries.
      final grandTotal = inv['grand_total_paise']! as int;
      final ledgerId = _uuid.v4();
      final ledgerPayload = <String, Object?>{
        'id': ledgerId,
        'business_id': businessId,
        'customer_id': inv['customer_id']! as String,
        'entry_date': nowIso,
        'entry_type': 'invoice_debit',
        'debit_paise': grandTotal,
        'credit_paise': 0,
        'source_type': 'invoice',
        'source_id': invoiceId,
        'description': 'Invoice $invoiceNumber',
        'created_at': nowIso,
        'created_by': actorProfileId,
        'sync_status': 'pending',
      };
      await txn.insert('ledger_entries', ledgerPayload);

      final snapshotMap = <String, Object?>{
        'invoice_number': invoiceNumber,
        'invoice_type': inv['invoice_type'],
        'tax_mode': inv['tax_mode'],
        'place_of_supply': inv['place_of_supply'],
        'invoice_date': inv['invoice_date'],
        'due_date': inv['due_date'],
        'business_name': inv['business_name_snapshot'],
        'business_gstin': inv['business_gstin_snapshot'],
        'business_address': inv['business_address_snapshot'],
        'customer_name': inv['customer_name_snapshot'],
        'customer_gstin': inv['customer_gstin_snapshot'],
        'customer_address': inv['customer_address_snapshot'],
        'totals': {
          'silver_subtotal_paise': inv['silver_subtotal_paise'],
          'making_charges_total_paise': inv['making_charges_total_paise'],
          'wastage_total_paise': inv['wastage_total_paise'],
          'discount_total_paise': inv['discount_total_paise'],
          'taxable_total_paise': inv['taxable_total_paise'],
          'cgst_total_paise': inv['cgst_total_paise'],
          'sgst_total_paise': inv['sgst_total_paise'],
          'igst_total_paise': inv['igst_total_paise'],
          'tax_total_paise': inv['tax_total_paise'],
          'round_off_paise': inv['round_off_paise'],
          'grand_total_paise': grandTotal,
          'amount_in_words': inv['amount_in_words'],
        },
        'terms_and_conditions': inv['terms_and_conditions'],
        'items': itemRows,
      };
      final snapshotJson = jsonEncode(snapshotMap);

      await txn.update(
        'invoices',
        {
          'invoice_number': invoiceNumber,
          'status': InvoiceStatus.finalized.dbValue,
          'document_snapshot_json': snapshotJson,
          'ledger_entry_id': ledgerId,
          'finalized_at': nowIso,
          'finalized_by': actorProfileId,
          'updated_at': nowIso,
          'updated_by': actorProfileId,
          'row_version': (inv['row_version'] as int? ?? 1) + 1,
          'sync_status': 'pending',
        },
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, invoiceId],
      );

      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'invoices',
        entityId: invoiceId,
        operation: 'update',
        payload: {
          'id': invoiceId,
          'invoice_number': invoiceNumber,
          'status': 'finalized',
          'grand_total_paise': grandTotal,
        },
        uuid: _uuid,
      );
      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'ledger_entries',
        entityId: ledgerId,
        operation: 'insert',
        payload: ledgerPayload,
        uuid: _uuid,
      );

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'invoice.finalized',
        entityType: 'invoices',
        entityId: invoiceId,
        after: {
          'invoice_number': invoiceNumber,
          'grand_total_paise': grandTotal,
          'ledger_entry_id': ledgerId,
        },
      );
    });

    final finalized = await getInvoiceById(
      businessId: businessId,
      invoiceId: invoiceId,
    );
    return finalized!;
  }

  @override
  Future<InvoiceRecord> cancelInvoice({
    required String businessId,
    required String invoiceId,
    required String reason,
    required BusinessRole actorRole,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (reason.trim().isEmpty) {
      throw ArgumentError('Cancellation reason is required.');
    }
    if (!actorRole.canOverrideNegativeStock &&
        actorRole != BusinessRole.manager) {
      throw StateError('Only owner or manager can cancel an invoice.');
    }

    final now = DateTime.now().toUtc().toIso8601String();
    await _db.transaction((txn) async {
      final invRows = await txn.query(
        'invoices',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, invoiceId],
        limit: 1,
      );
      if (invRows.isEmpty) {
        throw ArgumentError('Invoice not found in active business.');
      }
      final inv = invRows.first;
      final status = InvoiceStatus.fromDbValue(inv['status'] as String?);
      if (status == InvoiceStatus.cancelled) {
        throw StateError('Invoice is already cancelled.');
      }

      // If finalized, ensure no active payment allocations remain.
      if (status != InvoiceStatus.draft) {
        final allocRows = await txn.rawQuery(
          '''
          SELECT COALESCE(SUM(CASE WHEN is_reversal = 0 THEN amount_paise ELSE -amount_paise END), 0) AS paid
          FROM payment_allocations
          WHERE business_id = ? AND invoice_id = ?
          ''',
          [businessId, invoiceId],
        );
        final paid = (allocRows.first['paid'] as int?) ?? 0;
        if (paid > 0) {
          throw StateError(
            'Reverse allocated payments before cancelling this invoice.',
          );
        }

        // Reverse original invoice debit in ledger_entries.
        final origLedgerId = inv['ledger_entry_id'] as String?;
        final revId = _uuid.v4();
        await txn.insert('ledger_entries', {
          'id': revId,
          'business_id': businessId,
          'customer_id': inv['customer_id']! as String,
          'entry_date': now,
          'entry_type': 'reversal',
          'debit_paise': 0,
          'credit_paise': inv['grand_total_paise']! as int,
          'source_type': 'invoice_cancellation',
          'source_id': invoiceId,
          'reversal_of_id': origLedgerId,
          'description':
              'Cancellation of ${inv['invoice_number']}: ${reason.trim()}',
          'created_at': now,
          'created_by': actorProfileId,
          'sync_status': 'pending',
        });
      }

      await txn.update(
        'invoices',
        {
          'status': InvoiceStatus.cancelled.dbValue,
          'cancelled_at': now,
          'cancelled_by': actorProfileId,
          'cancellation_reason': reason.trim(),
          'updated_at': now,
          'updated_by': actorProfileId,
          'sync_status': 'pending',
        },
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, invoiceId],
      );

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'invoice.cancelled',
        entityType: 'invoices',
        entityId: invoiceId,
        reason: reason.trim(),
      );
    });

    final updated = await getInvoiceById(
      businessId: businessId,
      invoiceId: invoiceId,
    );
    return updated!;
  }

  @override
  Future<CreditNoteRecord> issueCreditNote({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required CreateCreditNoteInput input,
    required BusinessRole actorRole,
    String? actorProfileId,
    String? deviceId,
  }) async {
    if (input.reason.trim().isEmpty) {
      throw ArgumentError('A reason is required to issue a credit note.');
    }
    if (input.lines.isEmpty) {
      throw ArgumentError('Add at least one credit-note line.');
    }

    final cnId = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.transaction((txn) async {
      final invRows = await txn.query(
        'invoices',
        where: 'business_id = ? AND id = ?',
        whereArgs: [businessId, input.invoiceId],
        limit: 1,
      );
      if (invRows.isEmpty) {
        throw ArgumentError('Original invoice not found in active business.');
      }
      final inv = invRows.first;
      final invStatus = InvoiceStatus.fromDbValue(inv['status'] as String?);
      if (invStatus == InvoiceStatus.draft ||
          invStatus == InvoiceStatus.cancelled) {
        throw StateError(
          'Credit notes can only be issued against finalized invoices.',
        );
      }

      final invType = InvoiceType.fromDbValue(inv['invoice_type'] as String?);
      final taxMode = TaxMode.fromDbValue(inv['tax_mode'] as String?);
      final rounding = RoundingMode.fromDbValue(
        inv['rounding_mode'] as String?,
      );

      var taxableTotal = 0;
      var cgstTotal = 0;
      var sgstTotal = 0;
      var igstTotal = 0;
      final itemPayloads = <Map<String, Object?>>[];

      for (final line in input.lines) {
        if (line.taxableAmountPaise <= 0) {
          throw ArgumentError('Credit note line amount must be positive.');
        }
        final tax = InvoiceCalculator.calculateTaxSplit(
          taxableAmountPaise: line.taxableAmountPaise,
          invoiceType: invType,
          taxMode: taxMode,
          gstRatePctX10000: line.gstRatePctX10000,
          rounding: rounding,
        );
        final lineTotal =
            line.taxableAmountPaise +
            tax.cgstPaise +
            tax.sgstPaise +
            tax.igstPaise;
        taxableTotal += line.taxableAmountPaise;
        cgstTotal += tax.cgstPaise;
        sgstTotal += tax.sgstPaise;
        igstTotal += tax.igstPaise;

        itemPayloads.add({
          'id': _uuid.v4(),
          'business_id': businessId,
          'credit_note_id': cnId,
          'invoice_item_id': line.invoiceItemId,
          'product_id': line.productId,
          'description': line.description.trim(),
          'credited_qty': line.creditedQty,
          'credited_gross_weight_mg': line.creditedGrossWeightMg,
          'taxable_amount_paise': line.taxableAmountPaise,
          'gst_rate_pct_x10000': invType == InvoiceType.gst
              ? line.gstRatePctX10000
              : 0,
          'cgst_paise': tax.cgstPaise,
          'sgst_paise': tax.sgstPaise,
          'igst_paise': tax.igstPaise,
          'line_total_paise': lineTotal,
          'created_at': now,
          'sync_status': 'pending',
        });
      }

      final taxTotal = cgstTotal + sgstTotal + igstTotal;
      final grandCredit = taxableTotal + taxTotal;

      // Prevent credit notes exceeding remaining creditable invoice total.
      final existingCnRows = await txn.rawQuery(
        'SELECT COALESCE(SUM(total_amount_paise), 0) AS credited FROM credit_notes WHERE business_id = ? AND invoice_id = ?',
        [businessId, input.invoiceId],
      );
      final alreadyCredited = (existingCnRows.first['credited'] as int?) ?? 0;
      final invoiceTotal = inv['grand_total_paise']! as int;
      final remainingCreditable = invoiceTotal - alreadyCredited;
      if (grandCredit > remainingCreditable) {
        throw StateError(
          'Credit note (${MoneyPaise(grandCredit).formatInr()}) exceeds remaining creditable amount (${MoneyPaise(remainingCreditable).formatInr()}).',
        );
      }

      final fy = includeFiscalYear ? _fiscalYearCode(input.creditDate) : '';
      final cnNumber = await allocateDocumentNumberInTransaction(
        txn,
        businessId: businessId,
        docType: DocumentType.creditNote,
        deviceCode: deviceCode,
        fiscalYear: fy,
        uuid: _uuid,
      );

      // Post append-only credit_note entry to ledger_entries (NO stock mutation!).
      final ledgerId = _uuid.v4();
      final ledgerPayload = <String, Object?>{
        'id': ledgerId,
        'business_id': businessId,
        'customer_id': inv['customer_id']! as String,
        'entry_date': input.creditDate.toUtc().toIso8601String(),
        'entry_type': 'credit_note',
        'debit_paise': 0,
        'credit_paise': grandCredit,
        'source_type': 'credit_note',
        'source_id': cnId,
        'description': 'Credit Note $cnNumber against ${inv['invoice_number']}',
        'created_at': now,
        'created_by': actorProfileId,
        'sync_status': 'pending',
      };
      await txn.insert('ledger_entries', ledgerPayload);

      final cnPayload = <String, Object?>{
        'id': cnId,
        'business_id': businessId,
        'credit_note_number': cnNumber,
        'invoice_id': input.invoiceId,
        'customer_id': inv['customer_id']! as String,
        'credit_date': input.creditDate.toUtc().toIso8601String(),
        'reason': input.reason.trim(),
        'tax_mode': taxMode.dbValue,
        'taxable_total_paise': taxableTotal,
        'cgst_total_paise': cgstTotal,
        'sgst_total_paise': sgstTotal,
        'igst_total_paise': igstTotal,
        'tax_total_paise': taxTotal,
        'total_amount_paise': grandCredit,
        'ledger_entry_id': ledgerId,
        'status': 'issued',
        'created_at': now,
        'created_by': actorProfileId,
        'sync_status': 'pending',
      };
      await txn.insert('credit_notes', cnPayload);
      for (final ip in itemPayloads) {
        await txn.insert('credit_note_items', ip);
      }

      await recalculateInvoiceStatusInTransaction(
        txn,
        businessId: businessId,
        invoiceId: input.invoiceId,
      );

      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'credit_notes',
        entityId: cnId,
        operation: 'insert',
        payload: cnPayload,
        uuid: _uuid,
      );
      await enqueueOutboxEvent(
        txn,
        businessId: businessId,
        entityType: 'ledger_entries',
        entityId: ledgerId,
        operation: 'insert',
        payload: ledgerPayload,
        uuid: _uuid,
      );

      await insertAuditLog(
        txn,
        uuid: _uuid,
        businessId: businessId,
        actorProfileId: actorProfileId,
        deviceId: deviceId,
        action: 'credit_note.issued',
        entityType: 'credit_notes',
        entityId: cnId,
        after: {
          'credit_note_number': cnNumber,
          'invoice_id': input.invoiceId,
          'total_amount_paise': grandCredit,
        },
        reason: input.reason.trim(),
      );
    });

    final rows = await _db.query(
      'credit_notes',
      where: 'business_id = ? AND id = ?',
      whereArgs: [businessId, cnId],
      limit: 1,
    );
    final itemRows = await _db.query(
      'credit_note_items',
      where: 'business_id = ? AND credit_note_id = ?',
      whereArgs: [businessId, cnId],
    );
    return CreditNoteRecord.fromMap(
      rows.first,
      items: itemRows.map(CreditNoteItemRecord.fromMap).toList(),
    );
  }

  @override
  Future<void> refreshInvoiceStatuses(String businessId) async {
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'invoices',
        columns: ['id'],
        where:
            "business_id = ? AND status IN ('finalized', 'partially_paid', 'overdue')",
        whereArgs: [businessId],
      );
      for (final row in rows) {
        await recalculateInvoiceStatusInTransaction(
          txn,
          businessId: businessId,
          invoiceId: row['id']! as String,
        );
      }
    });
  }
}
