//
//  PPBranchModel.h
//  PurePetsAdmin
//
//  Branch model — maps to the `branches` Firestore collection (Schema V2).
//
//  Canonical backend authority: `Pure Pets Infra/functions/branches.js` (`adminBranchCommand`).
//  stockMode "branch"   → all agents in the branch share one stock pool
//  stockMode "perAgent" → each agent manages their own stock pool
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// ---------------------------------------------------------------------------
// MARK: - Stock Mode
// ---------------------------------------------------------------------------

typedef NS_ENUM(NSInteger, PPBranchStockMode) {
    PPBranchStockModePerAgent = 0,  // "perAgent" — agent-owned inventory
    PPBranchStockModeBranch   = 1   // "branch"   — shared branch inventory
};

// ---------------------------------------------------------------------------
// MARK: - Capability Keys
// ---------------------------------------------------------------------------

extern NSString * const PPBranchCapabilityPOS;
extern NSString * const PPBranchCapabilityPickup;
extern NSString * const PPBranchCapabilityDeliveryDispatch;
extern NSString * const PPBranchCapabilityLivePetQuarantine;
extern NSString * const PPBranchCapabilityHotel;
extern NSString * const PPBranchCapabilityGrooming;
extern NSString * const PPBranchCapabilityVet;

// ---------------------------------------------------------------------------
// MARK: - Model
// ---------------------------------------------------------------------------

/// Represents a physical or logical branch in the Pure Pets platform.
/// Maps directly to Firestore collection `branches` (Schema V2).
@interface PPBranchModel : NSObject <NSCopying>

// ── Identity ──────────────────────────────────────────────────────────────
@property (nonatomic, copy) NSString *branchID;   ///< Firestore document ID
@property (nonatomic, copy) NSString *code;       ///< Canonical code e.g. PP-BRCH-A1B2C3D4
@property (nonatomic, copy) NSString *ownerType;  ///< "platform" or "partner"
@property (nonatomic, copy) NSString *providerId; ///< Owner UID ("PUIDPOFFICILAL20262214" for official platform)
@property (nonatomic, copy) NSString *branchScope; ///< "platform_official" or "marketplace_provider"
@property (nonatomic, assign, readonly) BOOL isPartnerOwned;
@property (nonatomic, assign, readonly) BOOL isEmulatorTestFixture;
@property (nonatomic, assign, readonly) BOOL isCanonicalAdminBranch;

// ── Localized Name ────────────────────────────────────────────────────────
@property (nonatomic, copy) NSString *nameAr;
@property (nonatomic, copy) NSString *nameEn;

// ── Address, Qatar Blue Plate & Locale ────────────────────────────────────
@property (nonatomic, copy) NSString *address;
@property (nonatomic, copy, nullable) NSString *city;
@property (nonatomic, copy, nullable) NSString *zoneNumber;
@property (nonatomic, copy, nullable) NSString *streetNumber;
@property (nonatomic, copy, nullable) NSString *buildingNumber;
@property (nonatomic, copy) NSString *countryCode; ///< Default "QA"
@property (nonatomic, copy) NSString *timezone;    ///< Default "Asia/Qatar"
@property (nonatomic, copy) NSString *currency;    ///< Default "QAR"

// ── Contact Channels ──────────────────────────────────────────────────────
@property (nonatomic, copy) NSString *phone;
@property (nonatomic, copy, nullable) NSString *whatsapp;
@property (nonatomic, copy, nullable) NSString *email;

// ── Geolocation & Pickup Telemetry ────────────────────────────────────────
@property (nonatomic, assign) double latitude;
@property (nonatomic, assign) double longitude;
@property (nonatomic, copy, nullable) NSString *locationPoints;
@property (nonatomic, assign) BOOL hasCoordinates;

// ── State & Operational Topology ──────────────────────────────────────────
@property (nonatomic, assign) BOOL isActive;
@property (nonatomic, assign) BOOL isDefault;          ///< Exactly one active default branch
@property (nonatomic, assign) BOOL isConsumerAppStock; ///< Active consumer storefront stock branch
@property (nonatomic, assign) BOOL isDeleted;          ///< Soft-archived tombstone
@property (nonatomic, assign) PPBranchStockMode stockMode;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *capabilities;

// ── Enterprise Compliance & Governance Metadata ───────────────────────────
@property (nonatomic, copy, nullable) NSString *managerId;
@property (nonatomic, copy, nullable) NSString *managerName;
@property (nonatomic, copy, nullable) NSString *operatingHours;
@property (nonatomic, copy, nullable) NSDictionary<NSString *, NSDictionary<NSString *, id> *> *operatingSchedule;
@property (nonatomic, copy, nullable) NSString *taxNumber;
@property (nonatomic, copy, nullable) NSString *crNumber;

// ── Versioning & Audit Meta ───────────────────────────────────────────────
@property (nonatomic, assign) NSInteger schemaVersion;
@property (nonatomic, assign) NSInteger revision;
@property (nonatomic, strong, nullable) NSDate *createdAt;
@property (nonatomic, strong, nullable) NSDate *updatedAt;
@property (nonatomic, copy) NSString *createdBy;   ///< UID of staff who created this branch
@property (nonatomic, copy) NSString *updatedBy;   ///< UID of staff who last updated this branch
@property (nonatomic, strong, nullable) NSDate *archivedAt;
@property (nonatomic, copy, nullable) NSString *archivedBy;

// ── Future Compatibility ──────────────────────────────────────────────────
/// Unknown top-level Firestore fields are preserved here so no data is lost
/// when newer server/app versions write additional fields.
@property (nonatomic, copy) NSDictionary<NSString *, id> *extraFields;

// ── Serialization ─────────────────────────────────────────────────────────
+ (instancetype)fromDictionary:(NSDictionary *)dict withID:(NSString *)branchID;
- (NSDictionary *)toDictionary;

// ── Validation & Canonical Helpers ────────────────────────────────────────
/// Strict finite bounds check: lat ∈ [-90, 90], lng ∈ [-180, 180], non-zero.
+ (BOOL)isValidLatitude:(double)latitude longitude:(double)longitude;

/// Generates a canonical `PP-BRCH-XXXXXXXX` branch code.
+ (NSString *)canonicalBranchCodeForSeed:(nullable NSString *)seed;

/// Returns YES if `branchID` matches known synthetic emulator test fixture identifiers.
+ (BOOL)isEmulatorFixtureBranchID:(nullable NSString *)branchID;

/// Returns whether the given operational capability flag is enabled.
- (BOOL)hasCapability:(NSString *)capabilityKey;

/// Weighted 5-pillar metadata readiness score in [0.0, 1.0]:
/// Identity (20%) + Spatial Pickup (25%) + Contact (15%) + Operations (15%) + Compliance (25%).
- (double)metadataReadinessScore;

/// Formatted Qatar Blue Plate line (Zone · Street · Building) when any field is present.
- (nullable NSString *)formattedBluePlateAddress;

/// Returns the localized name for the current app language (AR/EN).
- (NSString *)localizedName;

/// Returns the localized stock-mode display string.
- (NSString *)localizedStockModeName;

/// Returns the raw canonical Firestore string for `stockMode` ("branch" or "perAgent").
- (NSString *)stockModeRawValue;

/// Converts a raw Firestore string (including legacy Console aliases) to PPBranchStockMode.
+ (PPBranchStockMode)stockModeFromRaw:(NSString *)raw;

@end

NS_ASSUME_NONNULL_END
