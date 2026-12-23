import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/app_settings_keys.dart';
import '../../../core/database/local_mutation_recorder.dart';
import '../../../core/services/app_clock.dart';
import '../../../core/services/id_generator.dart';
import '../../../shared/models/business.dart';
import '../../../shared/models/business_settings.dart';
import '../../../shared/models/sync_status.dart';
import '../../../shared/models/user_profile.dart';
import '../../../shared/models/user_role.dart';
import '../../../shared/repositories/business_repository.dart';

/// SQLite implementation of [BusinessRepository].
///
/// All business writes execute inside a single transaction along with
/// `audit_logs` and `sync_outbox` entries.
class SqliteBusinessRepository implements BusinessRepository {
  SqliteBusinessRepository({
    required this._database,
    required this._idGenerator,
    required this._clock,
    required this._mutationRecorder,
  });

  final AppDatabase _database;
  final IdGenerator _idGenerator;
  final AppClock _clock;
  final LocalMutationRecorder _mutationRecorder;

  Database get _db => _database.raw;

  @override
  Future<List<Business>> listBusinesses() async {
    final rows = await _db.query(
      'businesses',
      where: 'is_active = 1',
      orderBy: 'created_at ASC',
    );
    return rows.map(Business.fromMap).toList();
  }

  @override
  Future<Business?> getBusinessById(String businessId) async {
    final rows = await _db.query(
      'businesses',
      where: 'id = ?',
      whereArgs: [businessId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Business.fromMap(rows.first);
  }

  @override
  Future<BusinessSettings?> getSettings(String businessId) async {
    final rows = await _db.query(
      'business_settings',
      where: 'business_id = ?',
      whereArgs: [businessId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return BusinessSettings.fromMap(rows.first);
  }

  @override
  Future<UserProfile?> getLocalOwnerProfile() async {
    final profileId = await getAppSetting(AppSettingsKeys.localOwnerProfileId);
    if (profileId == null || profileId.isEmpty) return null;
    final rows = await _db.query(
      'profiles',
      where: 'id = ?',
      whereArgs: [profileId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return UserProfile.fromMap(rows.first);
  }

  @override
  Future<Business> createBusiness(CreateBusinessInput input) async {
    final now = _clock.nowIsoUtc();
    final businessId = _idGenerator.newId();
    final memberId = _idGenerator.newId();
    final normalizedDeviceCode = input.deviceSeriesCode.trim().toUpperCase();

    return _database.transaction((txn) async {
      // Reuse existing local owner profile if present; otherwise create it.
      final existingProfileRows = await txn.query(
        'app_settings',
        where: 'key = ?',
        whereArgs: [AppSettingsKeys.localOwnerProfileId],
        limit: 1,
      );

      String ownerProfileId;
      if (existingProfileRows.isNotEmpty) {
        ownerProfileId = existingProfileRows.first['value']! as String;
      } else {
        ownerProfileId = _idGenerator.newId();
        final profile = UserProfile(
          id: ownerProfileId,
          fullName: input.ownerName.trim(),
          email: _nullIfEmpty(input.email),
          phone: _nullIfEmpty(input.phone),
          isLocalOnly: true,
          createdAt: now,
          updatedAt: now,
        );
        await txn.insert('profiles', profile.toMap());
        await txn.insert('app_settings', {
          'key': AppSettingsKeys.localOwnerProfileId,
          'value': ownerProfileId,
          'updated_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }

      final business = Business(
        id: businessId,
        name: input.businessName.trim(),
        legalName: _nullIfEmpty(input.legalName),
        address: _nullIfEmpty(input.address),
        city: _nullIfEmpty(input.city),
        state: _nullIfEmpty(input.state),
        pinCode: _nullIfEmpty(input.pinCode),
        phone: _nullIfEmpty(input.phone),
        email: _nullIfEmpty(input.email),
        gstin: _nullIfEmpty(input.gstin)?.toUpperCase(),
        createdAt: now,
        updatedAt: now,
        createdBy: ownerProfileId,
        updatedBy: ownerProfileId,
      );
      await txn.insert('businesses', business.toMap());

      final membership = {
        'id': memberId,
        'business_id': businessId,
        'profile_id': ownerProfileId,
        'role': BusinessRole.owner.dbValue,
        'is_active': 1,
        'created_at': now,
        'updated_at': now,
        'created_by': ownerProfileId,
        'updated_by': ownerProfileId,
        'sync_status': SyncStatus.pending.dbValue,
        'version': 1,
      };
      await txn.insert('business_members', membership);

      final settings = BusinessSettings(
        businessId: businessId,
        defaultWeightUnit: input.defaultWeightUnit,
        enableGst: input.enableGst,
        defaultGstBps: input.defaultGstBps,
        defaultMarkupBps: input.defaultMarkupBps,
        roundingPolicy: input.roundingPolicy,
        invoicePrefix: input.invoicePrefix.trim().toUpperCase().isEmpty
            ? 'INV'
            : input.invoicePrefix.trim().toUpperCase(),
        createdAt: now,
        updatedAt: now,
        createdBy: ownerProfileId,
        updatedBy: ownerProfileId,
      );
      await txn.insert('business_settings', settings.toMap());

      // Save device-local settings (not synced).
      await txn.insert('app_settings', {
        'key': AppSettingsKeys.activeBusinessId,
        'value': businessId,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.insert('app_settings', {
        'key': AppSettingsKeys.deviceSeriesCode,
        'value': normalizedDeviceCode.isEmpty ? 'D1' : normalizedDeviceCode,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);

      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: businessId,
        entityType: 'businesses',
        entityId: businessId,
        operation: 'insert',
        payload: business.toMap(),
      );
      // Note: `business_members` is intentionally NOT enqueued to
      // `sync_outbox` because local `ownerProfileId` is local-only and cloud
      // ownership is established strictly via `bootstrap_business` RPC.
      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: businessId,
        entityType: 'business_settings',
        entityId: businessId,
        operation: 'insert',
        payload: settings.toMap(),
      );

      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: businessId,
        actorProfileId: ownerProfileId,
        action: 'business_created',
        entityType: 'businesses',
        entityId: businessId,
        after: business.toMap(),
        deviceCode: normalizedDeviceCode.isEmpty ? 'D1' : normalizedDeviceCode,
      );

      return business;
    });
  }

  @override
  Future<Business> updateBusiness(
    Business business, {
    String? actorProfileId,
  }) async {
    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final existingRows = await txn.query(
        'businesses',
        where: 'id = ?',
        whereArgs: [business.id],
        limit: 1,
      );
      if (existingRows.isEmpty) {
        throw StateError('Business ${business.id} not found.');
      }
      final before = existingRows.first;
      final updated = business.copyWith(
        updatedAt: now,
        updatedBy: actorProfileId ?? business.updatedBy,
        syncStatus: SyncStatus.pending,
        version: (before['version'] as int? ?? 1) + 1,
      );

      await txn.update(
        'businesses',
        updated.toMap(),
        where: 'id = ?',
        whereArgs: [business.id],
      );

      final deviceCode = await _getAppSettingTxn(
        txn,
        AppSettingsKeys.deviceSeriesCode,
      );

      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: business.id,
        entityType: 'businesses',
        entityId: business.id,
        operation: 'update',
        payload: updated.toMap(),
      );

      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: business.id,
        actorProfileId: actorProfileId,
        action: 'business_updated',
        entityType: 'businesses',
        entityId: business.id,
        before: before,
        after: updated.toMap(),
        deviceCode: deviceCode,
      );

      return updated;
    });
  }

  @override
  Future<BusinessSettings> updateSettings(
    BusinessSettings settings, {
    String? actorProfileId,
  }) async {
    final now = _clock.nowIsoUtc();
    return _database.transaction((txn) async {
      final existingRows = await txn.query(
        'business_settings',
        where: 'business_id = ?',
        whereArgs: [settings.businessId],
        limit: 1,
      );
      if (existingRows.isEmpty) {
        throw StateError(
          'Business settings for ${settings.businessId} not found.',
        );
      }
      final before = existingRows.first;
      final updated = settings.copyWith(
        updatedAt: now,
        updatedBy: actorProfileId ?? settings.updatedBy,
        syncStatus: SyncStatus.pending,
        version: (before['version'] as int? ?? 1) + 1,
      );

      await txn.update(
        'business_settings',
        updated.toMap(),
        where: 'business_id = ?',
        whereArgs: [settings.businessId],
      );

      final deviceCode = await _getAppSettingTxn(
        txn,
        AppSettingsKeys.deviceSeriesCode,
      );

      await _mutationRecorder.enqueueOutbox(
        txn,
        businessId: settings.businessId,
        entityType: 'business_settings',
        entityId: settings.businessId,
        operation: 'update',
        payload: updated.toMap(),
      );

      await _mutationRecorder.writeAuditLog(
        txn,
        businessId: settings.businessId,
        actorProfileId: actorProfileId,
        action: 'business_settings_updated',
        entityType: 'business_settings',
        entityId: settings.businessId,
        before: before,
        after: updated.toMap(),
        deviceCode: deviceCode,
      );

      return updated;
    });
  }

  @override
  Future<String?> getAppSetting(String key) async {
    final rows = await _db.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  @override
  Future<void> setAppSetting(String key, String value) async {
    await _db.insert('app_settings', {
      'key': key,
      'value': value,
      'updated_at': _clock.nowIsoUtc(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<String?> getActiveBusinessId() =>
      getAppSetting(AppSettingsKeys.activeBusinessId);

  @override
  Future<void> setActiveBusinessId(String businessId) async {
    final existing = await getBusinessById(businessId);
    if (existing == null || !existing.isActive) {
      throw StateError('Cannot switch to inactive or missing business.');
    }
    await setAppSetting(AppSettingsKeys.activeBusinessId, businessId);
  }

  @override
  Future<String> getDeviceSeriesCode() async {
    return (await getAppSetting(AppSettingsKeys.deviceSeriesCode)) ?? 'D1';
  }

  @override
  Future<void> setDeviceSeriesCode(String code) async {
    final normalized = code.trim().toUpperCase();
    if (normalized.isEmpty) {
      throw ArgumentError('Device series code cannot be empty.');
    }
    await setAppSetting(AppSettingsKeys.deviceSeriesCode, normalized);
  }

  @override
  Future<SyncHealthSummary> getSyncHealth({String? businessId}) async {
    final whereClause = businessId == null ? '' : 'AND business_id = ?';
    final args = businessId == null ? <Object?>[] : <Object?>[businessId];

    final pendingRes = await _db.rawQuery(
      "SELECT COUNT(*) AS cnt FROM sync_outbox WHERE status = 'pending' $whereClause",
      args,
    );
    final failedRes = await _db.rawQuery(
      "SELECT COUNT(*) AS cnt FROM sync_outbox WHERE status = 'failed' $whereClause",
      args,
    );
    final conflictRes = await _db.rawQuery(
      "SELECT COUNT(*) AS cnt FROM sync_conflicts WHERE status = 'open' $whereClause",
      args,
    );
    final lastSync = await getAppSetting(AppSettingsKeys.lastSuccessfulSyncAt);

    return SyncHealthSummary(
      pendingCount: Sqflite.firstIntValue(pendingRes) ?? 0,
      failedCount: Sqflite.firstIntValue(failedRes) ?? 0,
      conflictCount: Sqflite.firstIntValue(conflictRes) ?? 0,
      lastSuccessfulSyncAt: lastSync,
    );
  }

  @override
  Future<int> getAuditLogCount(String businessId) async {
    final res = await _db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM audit_logs WHERE business_id = ?',
      [businessId],
    );
    return Sqflite.firstIntValue(res) ?? 0;
  }

  Future<String?> _getAppSettingTxn(Transaction txn, String key) async {
    final rows = await txn.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  String? _nullIfEmpty(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }
}
