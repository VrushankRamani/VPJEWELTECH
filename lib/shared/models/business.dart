import '../../shared/models/sync_status.dart';

/// Represents an independent wholesale silver manufacturing business/shop.
class Business {
  const Business({
    required this.id,
    required this.name,
    this.legalName,
    this.address,
    this.city,
    this.state,
    this.pinCode,
    this.phone,
    this.email,
    this.gstin,
    this.logoPath,
    this.isActive = true,
    required this.createdAt,
    required this.updatedAt,
    this.createdBy,
    this.updatedBy,
    this.syncStatus = SyncStatus.pending,
    this.version = 1,
  });

  final String id;
  final String name;
  final String? legalName;
  final String? address;
  final String? city;
  final String? state;
  final String? pinCode;
  final String? phone;
  final String? email;
  final String? gstin;
  final String? logoPath;
  final bool isActive;
  final String createdAt;
  final String updatedAt;
  final String? createdBy;
  final String? updatedBy;
  final SyncStatus syncStatus;
  final int version;

  Business copyWith({
    String? name,
    String? legalName,
    String? address,
    String? city,
    String? state,
    String? pinCode,
    String? phone,
    String? email,
    String? gstin,
    String? logoPath,
    bool? isActive,
    String? updatedAt,
    String? updatedBy,
    SyncStatus? syncStatus,
    int? version,
  }) {
    return Business(
      id: id,
      name: name ?? this.name,
      legalName: legalName ?? this.legalName,
      address: address ?? this.address,
      city: city ?? this.city,
      state: state ?? this.state,
      pinCode: pinCode ?? this.pinCode,
      phone: phone ?? this.phone,
      email: email ?? this.email,
      gstin: gstin ?? this.gstin,
      logoPath: logoPath ?? this.logoPath,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      createdBy: createdBy,
      updatedBy: updatedBy ?? this.updatedBy,
      syncStatus: syncStatus ?? this.syncStatus,
      version: version ?? this.version,
    );
  }

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'legal_name': legalName,
    'address': address,
    'city': city,
    'state': state,
    'pin_code': pinCode,
    'phone': phone,
    'email': email,
    'gstin': gstin,
    'logo_path': logoPath,
    'is_active': isActive ? 1 : 0,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'created_by': createdBy,
    'updated_by': updatedBy,
    'sync_status': syncStatus.dbValue,
    'version': version,
  };

  factory Business.fromMap(Map<String, Object?> map) => Business(
    id: map['id']! as String,
    name: map['name']! as String,
    legalName: map['legal_name'] as String?,
    address: map['address'] as String?,
    city: map['city'] as String?,
    state: map['state'] as String?,
    pinCode: map['pin_code'] as String?,
    phone: map['phone'] as String?,
    email: map['email'] as String?,
    gstin: map['gstin'] as String?,
    logoPath: map['logo_path'] as String?,
    isActive: (map['is_active'] as int? ?? 1) == 1,
    createdAt: map['created_at']! as String,
    updatedAt: map['updated_at']! as String,
    createdBy: map['created_by'] as String?,
    updatedBy: map['updated_by'] as String?,
    syncStatus: SyncStatus.fromDb(map['sync_status'] as String?),
    version: map['version'] as int? ?? 1,
  );
}
