import '../models/business_models.dart';

/// Repository interface for multi-business setup, membership, and switching.
abstract interface class BusinessRepository {
  Future<List<Business>> listBusinesses();

  Future<ActiveBusinessSummary?> loadActiveBusiness();

  Future<ActiveBusinessSummary> createLocalBusinessWithOwner(
    CreateBusinessInput input,
  );

  Future<ActiveBusinessSummary> switchActiveBusiness(String businessId);

  Future<ActiveBusinessSummary> updateBusinessAndSettings({
    required String businessId,
    required String profileId,
    required UpdateBusinessSettingsInput input,
    String? deviceId,
  });

  Future<BusinessSettings?> getSettings(String businessId);

  Future<RegisteredDevice?> getCurrentDevice(String businessId);

  Future<int> countPendingOutbox(String businessId);
}
