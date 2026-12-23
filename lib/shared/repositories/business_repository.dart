import '../models/business.dart';
import '../models/business_enums.dart';
import '../models/business_settings.dart';
import '../models/user_profile.dart';

/// Input payload for creating a new local business with its owner profile and
/// initial configurable settings.
class CreateBusinessInput {
  const CreateBusinessInput({
    required this.businessName,
    required this.ownerName,
    this.legalName,
    this.address,
    this.city,
    this.state,
    this.pinCode,
    this.phone,
    this.email,
    this.gstin,
    this.defaultWeightUnit = WeightUnit.gram,
    this.enableGst = true,
    this.defaultGstBps = 300,
    this.defaultMarkupBps = 0,
    this.roundingPolicy = RoundingPolicy.halfUp,
    this.invoicePrefix = 'INV',
    this.deviceSeriesCode = 'D1',
  });

  final String businessName;
  final String ownerName;
  final String? legalName;
  final String? address;
  final String? city;
  final String? state;
  final String? pinCode;
  final String? phone;
  final String? email;
  final String? gstin;
  final WeightUnit defaultWeightUnit;
  final bool enableGst;
  final int defaultGstBps;
  final int defaultMarkupBps;
  final RoundingPolicy roundingPolicy;
  final String invoicePrefix;
  final String deviceSeriesCode;
}

/// Abstract repository contract for businesses, settings, and local session.
abstract class BusinessRepository {
  Future<List<Business>> listBusinesses();

  Future<Business?> getBusinessById(String businessId);

  Future<BusinessSettings?> getSettings(String businessId);

  Future<UserProfile?> getLocalOwnerProfile();

  /// Creates the business, ensures owner profile + owner membership + default
  /// settings exist, sets it active, logs audit history, and queues sync.
  Future<Business> createBusiness(CreateBusinessInput input);

  Future<Business> updateBusiness(Business business, {String? actorProfileId});

  Future<BusinessSettings> updateSettings(
    BusinessSettings settings, {
    String? actorProfileId,
  });

  Future<String?> getAppSetting(String key);

  Future<void> setAppSetting(String key, String value);

  Future<String?> getActiveBusinessId();

  Future<void> setActiveBusinessId(String businessId);

  Future<String> getDeviceSeriesCode();

  Future<void> setDeviceSeriesCode(String code);

  Future<SyncHealthSummary> getSyncHealth({String? businessId});

  Future<int> getAuditLogCount(String businessId);
}
