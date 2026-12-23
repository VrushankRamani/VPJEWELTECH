import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'app_settings_keys.dart';

/// Generates collision-free offline document numbers inside a SQLite transaction
/// using the business prefix + device-local `device_series_code` stored in
/// unsynced `app_settings` (e.g., `ORD-D1-0001`, `BAT-WIN1-0002`).
class DocumentNumberService {
  const DocumentNumberService();

  Future<String> nextNumber(
    Transaction txn, {
    required String businessId,
    required String docType,
    required String prefix,
  }) async {
    final deviceRows = await txn.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [AppSettingsKeys.deviceSeriesCode],
      limit: 1,
    );
    final rawDeviceCode = deviceRows.isEmpty
        ? 'D1'
        : (deviceRows.first['value'] as String? ?? 'D1');
    final deviceCode = rawDeviceCode.trim().toUpperCase().isEmpty
        ? 'D1'
        : rawDeviceCode.trim().toUpperCase();
    final cleanPrefix = prefix.trim().toUpperCase().isEmpty
        ? docType.toUpperCase()
        : prefix.trim().toUpperCase();

    final seriesPrefix = '$cleanPrefix-$deviceCode-';

    final existing = await txn.query(
      'document_sequences',
      columns: ['last_number'],
      where: 'business_id = ? AND doc_type = ? AND series_prefix = ?',
      whereArgs: [businessId, docType, seriesPrefix],
      limit: 1,
    );

    final nextSeq = existing.isEmpty
        ? 1
        : ((existing.first['last_number'] as int? ?? 0) + 1);

    if (existing.isEmpty) {
      await txn.insert('document_sequences', {
        'business_id': businessId,
        'doc_type': docType,
        'series_prefix': seriesPrefix,
        'last_number': nextSeq,
      });
    } else {
      await txn.update(
        'document_sequences',
        {'last_number': nextSeq},
        where: 'business_id = ? AND doc_type = ? AND series_prefix = ?',
        whereArgs: [businessId, docType, seriesPrefix],
      );
    }

    return '$seriesPrefix${nextSeq.toString().padLeft(4, '0')}';
  }
}
