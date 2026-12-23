import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import '../../../shared/models/business_models.dart';
import '../../../shared/repositories/sequence_repository.dart';

/// Transactional device-prefixed sequence allocator.
///
/// `document_sequences` is the sole source of truth for invoice and document
/// numbering. Each independently offline device must have a unique `device_code`
/// registered in `registered_devices`.
final class SqliteSequenceRepository implements SequenceRepository {
  SqliteSequenceRepository(this._db, {Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final Database _db;
  final Uuid _uuid;

  @override
  Future<String> allocateNextNumber({
    required String businessId,
    required DocumentType docType,
    required String deviceCode,
    String fiscalYear = '',
    String? prefixOverride,
  }) async {
    final normalizedCode = deviceCode.trim().toUpperCase();
    if (normalizedCode.isEmpty) {
      throw ArgumentError.value(
        deviceCode,
        'deviceCode',
        'device_code is required for device-prefixed sequences',
      );
    }
    final normalizedFy = fiscalYear.trim();

    return _db.transaction(
      (txn) => allocateDocumentNumberInTransaction(
        txn,
        businessId: businessId,
        docType: docType,
        deviceCode: normalizedCode,
        fiscalYear: normalizedFy,
        prefixOverride: prefixOverride,
        uuid: _uuid,
      ),
    );
  }

  @override
  Future<int> peekNextNumber({
    required String businessId,
    required DocumentType docType,
    required String deviceCode,
    String fiscalYear = '',
  }) async {
    final normalizedCode = deviceCode.trim().toUpperCase();
    final rows = await _db.query(
      'document_sequences',
      columns: ['next_number'],
      where:
          'business_id = ? AND doc_type = ? AND fiscal_year = ? AND device_code = ?',
      whereArgs: [
        businessId,
        docType.dbValue,
        fiscalYear.trim(),
        normalizedCode,
      ],
      limit: 1,
    );
    if (rows.isEmpty) return 1;
    return rows.first['next_number']! as int;
  }
}

/// Allocates the next device-prefixed document number inside an ALREADY OPEN
/// SQLite transaction so the number rolls back automatically if saving fails.
///
/// Example output: `ORD-2627-W1-0001`.
Future<String> allocateDocumentNumberInTransaction(
  DatabaseExecutor txn, {
  required String businessId,
  required DocumentType docType,
  required String deviceCode,
  String fiscalYear = '',
  String? prefixOverride,
  Uuid uuid = const Uuid(),
}) async {
  final normalizedCode = deviceCode.trim().toUpperCase();
  if (normalizedCode.isEmpty) {
    throw ArgumentError('device_code is required for document numbering.');
  }
  final normalizedFy = fiscalYear.trim();
  final now = DateTime.now().toUtc().toIso8601String();
  final prefix = (prefixOverride ?? docType.defaultPrefix).trim().toUpperCase();

  await txn.insert('document_sequences', {
    'id': uuid.v4(),
    'business_id': businessId,
    'doc_type': docType.dbValue,
    'fiscal_year': normalizedFy,
    'device_code': normalizedCode,
    'prefix': prefix,
    'next_number': 1,
    'updated_at': now,
    'sync_status': 'pending',
  }, conflictAlgorithm: ConflictAlgorithm.ignore);

  final rows = await txn.query(
    'document_sequences',
    where:
        'business_id = ? AND doc_type = ? AND fiscal_year = ? AND device_code = ?',
    whereArgs: [businessId, docType.dbValue, normalizedFy, normalizedCode],
    limit: 1,
  );
  if (rows.isEmpty) {
    throw StateError('Failed to initialize sequence row for $docType');
  }

  final row = rows.first;
  final seqId = row['id']! as String;
  final currentNumber = row['next_number']! as int;
  final storedPrefix = row['prefix']! as String;

  await txn.update(
    'document_sequences',
    {
      'next_number': currentNumber + 1,
      'updated_at': now,
      'sync_status': 'pending',
    },
    where: 'id = ? AND business_id = ?',
    whereArgs: [seqId, businessId],
  );

  final padded = currentNumber.toString().padLeft(4, '0');
  if (normalizedFy.isEmpty) {
    return '$storedPrefix-$normalizedCode-$padded';
  }
  return '$storedPrefix-$normalizedFy-$normalizedCode-$padded';
}
