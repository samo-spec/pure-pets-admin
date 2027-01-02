//
//  PPBranchModel.m
//  PurePetsAdmin
//
//  Firestore collection: "branches" (Canonical Schema V2)
//  Backend single-writer authority: Pure Pets Infra/functions/branches.js
//

#import "PPBranchModel.h"
#import "PPFirebaseCompat.h"
#import <math.h>

// ---------------------------------------------------------------------------
// MARK: - Capability Keys
// ---------------------------------------------------------------------------

NSString * const PPBranchCapabilityPOS               = @"pos";
NSString * const PPBranchCapabilityPickup            = @"pickup";
NSString * const PPBranchCapabilityDeliveryDispatch  = @"deliveryDispatch";
NSString * const PPBranchCapabilityLivePetQuarantine = @"livePetQuarantine";
NSString * const PPBranchCapabilityHotel             = @"hotel";
NSString * const PPBranchCapabilityGrooming          = @"grooming";
NSString * const PPBranchCapabilityVet               = @"vet";

// ---------------------------------------------------------------------------
// MARK: - Firestore Field Keys
// ---------------------------------------------------------------------------

static NSString * const kFldCode               = @"code";
static NSString * const kFldNameAr             = @"nameAr";
static NSString * const kFldNameEn             = @"nameEn";
static NSString * const kFldAddress            = @"address";
static NSString * const kFldCity               = @"city";
static NSString * const kFldZoneNumber         = @"zoneNumber";
static NSString * const kFldStreetNumber       = @"streetNumber";
static NSString * const kFldBuildingNumber     = @"buildingNumber";
static NSString * const kFldCountryCode        = @"countryCode";
static NSString * const kFldTimezone           = @"timezone";
static NSString * const kFldCurrency           = @"currency";
static NSString * const kFldPhone              = @"phone";
static NSString * const kFldWhatsapp           = @"whatsapp";
static NSString * const kFldEmail              = @"email";
static NSString * const kFldLatitude           = @"latitude";
static NSString * const kFldLongitude          = @"longitude";
static NSString * const kFldLocationPoints     = @"locationPoints";
static NSString * const kFldIsActive           = @"isActive";
static NSString * const kFldIsDefault          = @"isDefault";
static NSString * const kFldIsConsumerAppStock = @"isConsumerAppStock";
static NSString * const kFldIsDeleted          = @"isDeleted";
static NSString * const kFldStockMode          = @"stockMode";
static NSString * const kFldCapabilities       = @"capabilities";
static NSString * const kFldManagerId          = @"managerId";
static NSString * const kFldManagerName        = @"managerName";
static NSString * const kFldOperatingHours     = @"operatingHours";
static NSString * const kFldOperatingSchedule  = @"operatingSchedule";
static NSString * const kFldTaxNumber          = @"taxNumber";
static NSString * const kFldCrNumber           = @"crNumber";
static NSString * const kFldSchemaVersion      = @"schemaVersion";
static NSString * const kFldRevision           = @"revision";
static NSString * const kFldCreatedAt          = @"createdAt";
static NSString * const kFldUpdatedAt          = @"updatedAt";
static NSString * const kFldCreatedBy          = @"createdBy";
static NSString * const kFldUpdatedBy          = @"updatedBy";
static NSString * const kFldArchivedAt         = @"archivedAt";
static NSString * const kFldArchivedBy         = @"archivedBy";

static NSString * const kStockModePerAgent = @"perAgent";
static NSString * const kStockModeBranch   = @"branch";

// ---------------------------------------------------------------------------
// MARK: - Helpers
// ---------------------------------------------------------------------------

static NSString * _Nullable PPBranchOptionalTrimmed(id _Nullable raw) {
    NSString *s = [PPSafeString(raw) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return s.length > 0 ? s : nil;
}

static BOOL PPBranchParseStrictDouble(id _Nullable raw, double *outValue) {
    if (!raw || raw == [NSNull null]) return NO;
    if ([raw isKindOfClass:[NSNumber class]]) {
        if (strcmp([(NSNumber *)raw objCType], @encode(BOOL)) == 0) return NO;
        double v = [(NSNumber *)raw doubleValue];
        if (!isfinite(v)) return NO;
        if (outValue) *outValue = v;
        return YES;
    }
    if ([raw isKindOfClass:[NSString class]]) {
        NSString *trimmed = [(NSString *)raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length == 0) return NO;
        NSScanner *scanner = [NSScanner scannerWithString:trimmed];
        double v = 0.0;
        if ([scanner scanDouble:&v] && scanner.isAtEnd && isfinite(v)) {
            if (outValue) *outValue = v;
            return YES;
        }
    }
    return NO;
}

static NSDictionary<NSString *, NSNumber *> *PPBranchDefaultCapabilities(void) {
    return @{
        PPBranchCapabilityPOS: @YES,
        PPBranchCapabilityPickup: @YES,
        PPBranchCapabilityDeliveryDispatch: @YES,
        PPBranchCapabilityLivePetQuarantine: @NO,
        PPBranchCapabilityHotel: @NO,
        PPBranchCapabilityGrooming: @NO,
        PPBranchCapabilityVet: @NO,
    };
}

// ---------------------------------------------------------------------------
// MARK: - Implementation
// ---------------------------------------------------------------------------

@implementation PPBranchModel

- (instancetype)init {
    if (self = [super init]) {
        _branchID = @"";
        _code = @"";
        _nameAr = @"";
        _nameEn = @"";
        _address = @"";
        _countryCode = @"QA";
        _timezone = @"Asia/Qatar";
        _currency = @"QAR";
        _phone = @"";
        _isActive = YES;
        _isDefault = NO;
        _isConsumerAppStock = NO;
        _isDeleted = NO;
        _stockMode = PPBranchStockModePerAgent;
        _capabilities = PPBranchDefaultCapabilities();
        _schemaVersion = 2;
        _revision = 0;
        _createdBy = @"";
        _updatedBy = @"";
        _extraFields = @{};
    }
    return self;
}

+ (NSSet<NSString *> *)pp_knownKeys {
    static NSSet *set;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSSet setWithArray:@[
            kFldCode,
            kFldNameAr, kFldNameEn,
            @"name",
            kFldAddress,
            kFldCity,
            kFldZoneNumber,
            kFldStreetNumber,
            kFldBuildingNumber,
            kFldCountryCode,
            kFldTimezone,
            kFldCurrency,
            kFldPhone,
            kFldWhatsapp,
            kFldEmail,
            kFldLatitude,
            kFldLongitude,
            kFldLocationPoints,
            @"lat",
            @"lng",
            kFldIsActive,
            kFldIsDefault,
            kFldIsConsumerAppStock,
            @"isUserAppStock",
            @"isConsumerStockBranch",
            kFldIsDeleted,
            kFldStockMode,
            kFldCapabilities,
            kFldManagerId,
            kFldManagerName,
            kFldOperatingHours,
            kFldOperatingSchedule,
            kFldTaxNumber,
            kFldCrNumber,
            kFldSchemaVersion,
            kFldRevision,
            kFldCreatedAt,
            kFldUpdatedAt,
            kFldCreatedBy,
            kFldUpdatedBy,
            kFldArchivedAt,
            kFldArchivedBy,
            @"ownerType",
            @"providerId",
            @"ownerId",
            @"ownerID",
            @"branchScope",
        ]];
    });
    return set;
}

// ---------------------------------------------------------------------------
// MARK: - Validation & Canonical Code Helpers
// ---------------------------------------------------------------------------

+ (BOOL)isValidLatitude:(double)latitude longitude:(double)longitude {
    if (!isfinite(latitude) || !isfinite(longitude)) return NO;
    if (fabs(latitude) > 90.0 || fabs(longitude) > 180.0) return NO;
    return (fabs(latitude) > 0.0001 || fabs(longitude) > 0.0001);
}

+ (NSString *)canonicalBranchCodeForSeed:(nullable NSString *)seed {
    NSString *source = seed.length > 0 ? seed : [[NSUUID UUID] UUIDString];
    NSCharacterSet *nonAlnum = [[NSCharacterSet alphanumericCharacterSet] invertedSet];
    NSString *cleaned = [[[source componentsSeparatedByCharactersInSet:nonAlnum] componentsJoinedByString:@""] uppercaseString];
    if (cleaned.length < 8) {
        NSString *pad = [[[[NSUUID UUID] UUIDString] stringByReplacingOccurrencesOfString:@"-" withString:@""] uppercaseString];
        cleaned = [cleaned stringByAppendingString:pad];
    }
    NSString *token = [cleaned substringToIndex:8];
    return [NSString stringWithFormat:@"PP-BRCH-%@", token];
}

+ (BOOL)isEmulatorFixtureBranchID:(nullable NSString *)branchID {
    NSString *trimmed = [[PPSafeString(branchID) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    if (trimmed.length == 0) return NO;
    return [trimmed hasPrefix:@"official-branch-"];
}

// ---------------------------------------------------------------------------
// MARK: - Factory
// ---------------------------------------------------------------------------

+ (instancetype)fromDictionary:(NSDictionary *)dict withID:(NSString *)branchID {
    PPBranchModel *m = [[PPBranchModel alloc] init];
    NSDictionary *d  = PPSafeDict(dict);

    m.branchID = PPSafeString(branchID);
    m.code     = PPSafeString(d[kFldCode]);

    NSString *rawOwnerType = PPSafeString(d[@"ownerType"]).lowercaseString;
    NSString *rawBranchScope = PPSafeString(d[@"branchScope"]);
    NSString *rawProviderId = PPSafeString(d[@"providerId"]);
    if (rawProviderId.length == 0) rawProviderId = PPSafeString(d[@"ownerId"]);
    if (rawProviderId.length == 0) rawProviderId = PPSafeString(d[@"ownerID"]);
    BOOL partner = [rawOwnerType isEqualToString:@"partner"] ||
                   [rawBranchScope isEqualToString:@"marketplace_provider"] ||
                   (rawProviderId.length > 0 &&
                    ![rawProviderId isEqualToString:@"platform"] &&
                    ![rawProviderId isEqualToString:@"PUIDPOFFICILAL20262214"]);
    m.ownerType = partner ? @"partner" : @"platform";
    m.providerId = rawProviderId.length > 0 ? rawProviderId : (partner ? @"" : @"PUIDPOFFICILAL20262214");
    m.branchScope = partner ? @"marketplace_provider" : @"platform_official";

    // Name — support both flat (nameAr / nameEn) and nested ({ ar, en }) shapes.
    NSDictionary *nameDict = ([d[@"name"] isKindOfClass:NSDictionary.class])
                             ? (NSDictionary *)d[@"name"] : @{};
    NSString *legacySingleName = ([d[@"name"] isKindOfClass:NSString.class])
                                 ? PPSafeString(d[@"name"]) : @"";

    NSString *flatAr = PPSafeString(d[kFldNameAr]);
    NSString *flatEn = PPSafeString(d[kFldNameEn]);

    m.nameAr = flatAr.length ? flatAr : PPSafeString(nameDict[@"ar"]);
    m.nameEn = flatEn.length ? flatEn : (PPSafeString(nameDict[@"en"]).length ? PPSafeString(nameDict[@"en"]) : legacySingleName);

    // Address, Blue Plate & Locale
    m.address        = PPSafeString(d[kFldAddress]);
    m.city           = PPBranchOptionalTrimmed(d[kFldCity]);
    m.zoneNumber     = PPBranchOptionalTrimmed(d[kFldZoneNumber]);
    m.streetNumber   = PPBranchOptionalTrimmed(d[kFldStreetNumber]);
    m.buildingNumber = PPBranchOptionalTrimmed(d[kFldBuildingNumber]);
    m.countryCode    = PPBranchOptionalTrimmed(d[kFldCountryCode]) ?: @"QA";
    m.timezone       = PPBranchOptionalTrimmed(d[kFldTimezone]) ?: @"Asia/Qatar";
    m.currency       = PPBranchOptionalTrimmed(d[kFldCurrency]) ?: @"QAR";

    // Contact Channels
    m.phone    = PPSafeString(d[kFldPhone]);
    m.whatsapp = PPBranchOptionalTrimmed(d[kFldWhatsapp]);
    m.email    = PPBranchOptionalTrimmed(d[kFldEmail]);

    // Coordinates & Pickup Telemetry (strict finite + range validation)
    double lat = 0.0;
    double lng = 0.0;
    BOOL hasCoords = NO;

    double candidateLat = 0.0, candidateLng = 0.0;
    if (PPBranchParseStrictDouble(d[kFldLatitude], &candidateLat) &&
        PPBranchParseStrictDouble(d[kFldLongitude], &candidateLng) &&
        [self isValidLatitude:candidateLat longitude:candidateLng]) {
        lat = candidateLat;
        lng = candidateLng;
        hasCoords = YES;
    } else if (PPBranchParseStrictDouble(d[@"lat"], &candidateLat) &&
               PPBranchParseStrictDouble(d[@"lng"], &candidateLng) &&
               [self isValidLatitude:candidateLat longitude:candidateLng]) {
        lat = candidateLat;
        lng = candidateLng;
        hasCoords = YES;
    }

    NSString *locPoints = PPBranchOptionalTrimmed(d[kFldLocationPoints]);
    if (!hasCoords && locPoints.length > 0) {
        NSArray<NSString *> *parts = [locPoints componentsSeparatedByString:@","];
        if (parts.count == 2 &&
            PPBranchParseStrictDouble(parts[0], &candidateLat) &&
            PPBranchParseStrictDouble(parts[1], &candidateLng) &&
            [self isValidLatitude:candidateLat longitude:candidateLng]) {
            lat = candidateLat;
            lng = candidateLng;
            hasCoords = YES;
        }
    }

    m.latitude       = hasCoords ? lat : 0.0;
    m.longitude      = hasCoords ? lng : 0.0;
    m.hasCoordinates = hasCoords;
    m.locationPoints = hasCoords ? [NSString stringWithFormat:@"%.6f,%.6f", lat, lng] : nil;

    // Operational State
    m.isActive           = (d[kFldIsActive] == nil || [d[kFldIsActive] isEqual:@YES]) && ![d[@"active"] isEqual:@NO];
    m.isDefault          = [d[kFldIsDefault] boolValue];
    m.isConsumerAppStock = d[kFldIsConsumerAppStock] != nil
        ? [d[kFldIsConsumerAppStock] isEqual:@YES]
        : ([d[@"isUserAppStock"] isEqual:@YES] || [d[@"isConsumerStockBranch"] isEqual:@YES]);
    m.isDeleted          = [d[kFldIsDeleted] boolValue];
    m.stockMode          = [self stockModeFromRaw:PPSafeString(d[kFldStockMode])];

    // Capabilities
    NSMutableDictionary<NSString *, NSNumber *> *caps = [PPBranchDefaultCapabilities() mutableCopy];
    if ([d[kFldCapabilities] isKindOfClass:[NSDictionary class]]) {
        NSDictionary *rawCaps = (NSDictionary *)d[kFldCapabilities];
        for (NSString *capKey in caps.allKeys) {
            id rawVal = rawCaps[capKey];
            if ([rawVal isKindOfClass:[NSNumber class]]) {
                caps[capKey] = @([rawVal boolValue]);
            }
        }
    }
    m.capabilities = [caps copy];

    // Enterprise Compliance & Governance Metadata
    m.managerId      = PPBranchOptionalTrimmed(d[kFldManagerId]);
    m.managerName    = PPBranchOptionalTrimmed(d[kFldManagerName]);
    m.operatingHours = PPBranchOptionalTrimmed(d[kFldOperatingHours]);
    m.taxNumber      = PPBranchOptionalTrimmed(d[kFldTaxNumber]);
    m.crNumber       = PPBranchOptionalTrimmed(d[kFldCrNumber]);
    if ([d[kFldOperatingSchedule] isKindOfClass:[NSDictionary class]]) {
        m.operatingSchedule = [(NSDictionary *)d[kFldOperatingSchedule] copy];
    }

    // Versioning & Audit Meta
    m.schemaVersion = d[kFldSchemaVersion] != nil ? [d[kFldSchemaVersion] integerValue] : 1;
    m.revision      = d[kFldRevision] != nil ? [d[kFldRevision] integerValue] : 0;
    m.createdAt     = PPSafeDate(d[kFldCreatedAt]);
    m.updatedAt     = PPSafeDate(d[kFldUpdatedAt]);
    m.createdBy     = PPSafeString(d[kFldCreatedBy]);
    m.updatedBy     = PPSafeString(d[kFldUpdatedBy]);
    m.archivedAt    = PPSafeDate(d[kFldArchivedAt]);
    m.archivedBy    = PPBranchOptionalTrimmed(d[kFldArchivedBy]);

    // Preserve unknown fields for forward-compatibility.
    NSMutableDictionary *extras = [d mutableCopy];
    [extras removeObjectsForKeys:[[self pp_knownKeys] allObjects]];
    m.extraFields = extras.copy ?: @{};

    return m;
}

// ---------------------------------------------------------------------------
// MARK: - Stock Mode Parsing
// ---------------------------------------------------------------------------

+ (PPBranchStockMode)stockModeFromRaw:(NSString *)raw {
    NSString *lower = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    if ([lower isEqualToString:@"branch"] ||
        [lower isEqualToString:@"shared"]) {
        return PPBranchStockModeBranch;
    }
    return PPBranchStockModePerAgent;
}

// ---------------------------------------------------------------------------
// MARK: - Serialization
// ---------------------------------------------------------------------------

- (NSDictionary *)toDictionary {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];

    [d addEntriesFromDictionary:PPSafeDict(self.extraFields)];

    d[kFldCode]    = PPSafeString(self.code);
    d[kFldNameAr]  = PPSafeString(self.nameAr);
    d[kFldNameEn]  = PPSafeString(self.nameEn);
    d[@"name"]     = @{
        @"ar": PPSafeString(self.nameAr),
        @"en": PPSafeString(self.nameEn)
    };

    d[kFldAddress]     = PPSafeString(self.address);
    d[kFldCountryCode] = self.countryCode.length ? self.countryCode : @"QA";
    d[kFldTimezone]    = self.timezone.length ? self.timezone : @"Asia/Qatar";
    d[kFldCurrency]    = self.currency.length ? self.currency : @"QAR";
    d[kFldPhone]       = PPSafeString(self.phone);

    if (self.city.length)           d[kFldCity]           = self.city;
    if (self.zoneNumber.length)     d[kFldZoneNumber]     = self.zoneNumber;
    if (self.streetNumber.length)   d[kFldStreetNumber]   = self.streetNumber;
    if (self.buildingNumber.length) d[kFldBuildingNumber] = self.buildingNumber;
    if (self.whatsapp.length)       d[kFldWhatsapp]       = self.whatsapp;
    if (self.email.length)          d[kFldEmail]          = self.email;

    if (self.hasCoordinates && [PPBranchModel isValidLatitude:self.latitude longitude:self.longitude]) {
        d[kFldLatitude]       = @(self.latitude);
        d[kFldLongitude]      = @(self.longitude);
        d[kFldLocationPoints] = [NSString stringWithFormat:@"%.6f,%.6f", self.latitude, self.longitude];
    }

    d[kFldIsActive]           = @(self.isActive);
    d[kFldIsDefault]          = @(self.isDefault);
    d[kFldIsConsumerAppStock] = @(self.isConsumerAppStock);
    d[kFldIsDeleted]          = @(self.isDeleted);
    d[kFldStockMode]          = [self stockModeRawValue];
    d[kFldCapabilities]       = self.capabilities ?: PPBranchDefaultCapabilities();

    if (self.managerId.length)         d[kFldManagerId]         = self.managerId;
    if (self.managerName.length)       d[kFldManagerName]       = self.managerName;
    if (self.operatingHours.length)    d[kFldOperatingHours]    = self.operatingHours;
    if (self.operatingSchedule.count)  d[kFldOperatingSchedule] = self.operatingSchedule;
    if (self.taxNumber.length)         d[kFldTaxNumber]         = self.taxNumber;
    if (self.crNumber.length)          d[kFldCrNumber]          = self.crNumber;

    d[kFldSchemaVersion] = @(self.schemaVersion > 0 ? self.schemaVersion : 2);
    d[kFldRevision]      = @(MAX(0, self.revision));

    if (self.createdAt)           d[kFldCreatedAt]  = self.createdAt;
    if (self.updatedAt)           d[kFldUpdatedAt]  = self.updatedAt;
    if (self.createdBy.length)    d[kFldCreatedBy]  = self.createdBy;
    if (self.updatedBy.length)    d[kFldUpdatedBy]  = self.updatedBy;
    if (self.archivedAt)          d[kFldArchivedAt] = self.archivedAt;
    if (self.archivedBy.length)   d[kFldArchivedBy] = self.archivedBy;

    return [d copy];
}

// ---------------------------------------------------------------------------
// MARK: - Domain Helpers
// ---------------------------------------------------------------------------

- (BOOL)hasCapability:(NSString *)capabilityKey {
    if (capabilityKey.length == 0) return NO;
    NSNumber *flag = self.capabilities[capabilityKey];
    return flag != nil ? flag.boolValue : NO;
}

- (double)metadataReadinessScore {
    // 5-pillar weighted operational readiness (total = 1.00):
    // 1. Identity (0.20): bilingual name + code
    // 2. Spatial Pickup (0.25): valid coordinates + address
    // 3. Contact (0.15): phone + optional secondary channel (whatsapp/email)
    // 4. Operations (0.15): operatingHours + assigned manager
    // 5. Enterprise Compliance (0.25): crNumber + taxNumber
    double score = 0.0;

    BOOL hasAr = [self.nameAr stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length > 0;
    BOOL hasEn = [self.nameEn stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length > 0;
    BOOL hasCode = [self.code stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length > 0;
    if (hasAr && hasEn) score += 0.14;
    else if (hasAr || hasEn) score += 0.08;
    if (hasCode) score += 0.06;

    BOOL hasAddr = [self.address stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length > 0;
    if (self.hasCoordinates && [PPBranchModel isValidLatitude:self.latitude longitude:self.longitude]) score += 0.17;
    if (hasAddr) score += 0.08;

    BOOL hasPhone = [self.phone stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length > 0;
    BOOL hasSecondaryContact = self.whatsapp.length > 0 || self.email.length > 0;
    if (hasPhone) score += 0.11;
    if (hasSecondaryContact) score += 0.04;

    if (self.operatingHours.length > 0 || self.operatingSchedule.count > 0) score += 0.08;
    if (self.managerId.length > 0) score += 0.07;

    if (self.crNumber.length > 0) score += 0.13;
    if (self.taxNumber.length > 0) score += 0.12;

    return fmin(1.0, fmax(0.0, score));
}

- (nullable NSString *)formattedBluePlateAddress {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    BOOL rtl = [Language isRTL];
    if (self.zoneNumber.length) {
        [parts addObject:[NSString stringWithFormat:@"%@ %@", rtl ? @"منطقة" : @"Zone", self.zoneNumber]];
    }
    if (self.streetNumber.length) {
        [parts addObject:[NSString stringWithFormat:@"%@ %@", rtl ? @"شارع" : @"St", self.streetNumber]];
    }
    if (self.buildingNumber.length) {
        [parts addObject:[NSString stringWithFormat:@"%@ %@", rtl ? @"مبنى" : @"Bldg", self.buildingNumber]];
    }
    if (self.city.length) {
        [parts addObject:self.city];
    }
    return parts.count > 0 ? [parts componentsJoinedByString:@" · "] : nil;
}

- (BOOL)isPartnerOwned {
    NSString *ownerType = [self.ownerType lowercaseString];
    if ([ownerType isEqualToString:@"partner"]) return YES;
    if ([self.branchScope isEqualToString:@"marketplace_provider"]) return YES;
    if (self.providerId.length > 0 &&
        ![self.providerId isEqualToString:@"platform"] &&
        ![self.providerId isEqualToString:@"PUIDPOFFICILAL20262214"]) {
        return YES;
    }
    return NO;
}

- (BOOL)isEmulatorTestFixture {
    if ([PPBranchModel isEmulatorFixtureBranchID:self.branchID]) return YES;
    NSString *trimmedCode = [[PPSafeString(self.code) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] uppercaseString];
    if ([trimmedCode hasPrefix:@"OFFICIAL-BRANCH-"]) return YES;
    NSString *trimmedAddress = [[PPSafeString(self.address) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    if ([trimmedAddress isEqualToString:@"emulator test address"]) return YES;
    return NO;
}

- (BOOL)isCanonicalAdminBranch {
    return !self.isDeleted && !self.isPartnerOwned && !self.isEmulatorTestFixture;
}

- (NSString *)stockModeRawValue {
    switch (self.stockMode) {
        case PPBranchStockModeBranch:   return kStockModeBranch;
        case PPBranchStockModePerAgent: return kStockModePerAgent;
    }
    return kStockModePerAgent;
}

- (NSString *)localizedName {
    BOOL arabic = [Language isRTL];
    if (arabic) return self.nameAr.length ? self.nameAr : (self.nameEn.length ? self.nameEn : self.code);
    return       self.nameEn.length ? self.nameEn : (self.nameAr.length ? self.nameAr : self.code);
}

- (NSString *)localizedStockModeName {
    BOOL arabic = [Language isRTL];
    switch (self.stockMode) {
        case PPBranchStockModeBranch:
            return arabic ? @"مخزون مشترك" : @"Branch Stock";
        case PPBranchStockModePerAgent:
            return arabic ? @"مخزون الوكيل" : @"Per Agent";
    }
    return arabic ? @"مخزون الوكيل" : @"Per Agent";
}

// ---------------------------------------------------------------------------
// MARK: - NSCopying
// ---------------------------------------------------------------------------

- (id)copyWithZone:(NSZone *)zone {
    PPBranchModel *copy      = [[PPBranchModel allocWithZone:zone] init];
    copy.branchID            = self.branchID;
    copy.code                = self.code;
    copy.ownerType           = self.ownerType;
    copy.providerId          = self.providerId;
    copy.branchScope         = self.branchScope;
    copy.nameAr              = self.nameAr;
    copy.nameEn              = self.nameEn;
    copy.address             = self.address;
    copy.city                = self.city;
    copy.zoneNumber          = self.zoneNumber;
    copy.streetNumber        = self.streetNumber;
    copy.buildingNumber      = self.buildingNumber;
    copy.countryCode         = self.countryCode;
    copy.timezone            = self.timezone;
    copy.currency            = self.currency;
    copy.phone               = self.phone;
    copy.whatsapp            = self.whatsapp;
    copy.email               = self.email;
    copy.latitude            = self.latitude;
    copy.longitude           = self.longitude;
    copy.locationPoints      = self.locationPoints;
    copy.hasCoordinates      = self.hasCoordinates;
    copy.isActive            = self.isActive;
    copy.isDefault           = self.isDefault;
    copy.isConsumerAppStock  = self.isConsumerAppStock;
    copy.isDeleted           = self.isDeleted;
    copy.stockMode           = self.stockMode;
    copy.capabilities        = self.capabilities;
    copy.managerId           = self.managerId;
    copy.managerName         = self.managerName;
    copy.operatingHours      = self.operatingHours;
    copy.operatingSchedule   = self.operatingSchedule;
    copy.taxNumber           = self.taxNumber;
    copy.crNumber            = self.crNumber;
    copy.schemaVersion       = self.schemaVersion;
    copy.revision            = self.revision;
    copy.createdAt           = self.createdAt;
    copy.updatedAt           = self.updatedAt;
    copy.createdBy           = self.createdBy;
    copy.updatedBy           = self.updatedBy;
    copy.archivedAt          = self.archivedAt;
    copy.archivedBy          = self.archivedBy;
    copy.extraFields         = self.extraFields;
    return copy;
}

@end
