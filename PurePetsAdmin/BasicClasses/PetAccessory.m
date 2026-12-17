#import "PetAccessory.h"
#import "ArabicNormalizer.h"
#import "MainKindsArrayManager.h"
#import "PPBranchContextManager.h"
#import "PPBranchModel.h"
#import <math.h>

@interface PetImageItem (PPAccessoryMetadata)
+ (nullable instancetype)itemWithMediaMetadata:(NSDictionary *)metadata;
@end

@implementation PetImageItem (PPAccessoryMetadata)
+ (nullable instancetype)itemWithMediaMetadata:(NSDictionary *)metadata {
    if (![metadata isKindOfClass:NSDictionary.class]) {
        return nil;
    }
    id rawMediaType = metadata[@"media_type"] ?: metadata[@"mediaType"];
    NSString *mediaType = [rawMediaType isKindOfClass:NSString.class] ? [(NSString *)rawMediaType lowercaseString] : @"image";
    BOOL isVideo = [mediaType isEqualToString:@"video"];
    NSString *url = isVideo ? metadata[@"thumbnail_url"] : metadata[@"url"];
    if (![url isKindOfClass:NSString.class] || url.length == 0) {
        if (!isVideo) url = metadata[@"thumbnail_url"];
    }
    if (![url isKindOfClass:NSString.class] || url.length == 0) {
        return nil;
    }
    id widthValue = metadata[@"width"];
    id heightValue = metadata[@"height"];
    CGFloat width = [widthValue respondsToSelector:@selector(doubleValue)] ? [widthValue doubleValue] : 0.0;
    CGFloat height = [heightValue respondsToSelector:@selector(doubleValue)] ? [heightValue doubleValue] : 0.0;
    NSString *blurHash = [metadata[@"blurHash"] isKindOfClass:NSString.class] ? metadata[@"blurHash"] : nil;
    return [[PetImageItem alloc] initWithURL:url width:width height:height blurHash:blurHash];
}
@end


@import Firebase;
@import FirebaseAuth;
@import FirebaseMessaging;

#ifdef DEBUG
BOOL const isPPDebugMode = YES;
#else
BOOL const isPPDebugMode = NO;
#endif

@interface PetAccessory ()
@property (nonatomic, copy) NSString *searchTitle;
@property (nonatomic, assign, readwrite) BOOL hasResolvedSellingPrice;
+ (UIViewController *)pp_topViewController;
+ (UIViewController *)pp_topViewControllerFromRoot:(UIViewController *)rootViewController;
@end

static NSDate *PPDateFromFirestoreValue(id value) {
    if (!value || [value isKindOfClass:[NSNull class]]) {
        return [NSDate distantPast];
    }
    if ([value isKindOfClass:NSDate.class]) {
        return (NSDate *)value;
    }
    if ([value isKindOfClass:FIRTimestamp.class]) {
        return [(FIRTimestamp *)value dateValue];
    }
    if ([value isKindOfClass:NSNumber.class]) {
        NSTimeInterval t = [(NSNumber *)value doubleValue];
        if (t > 10000000000.0) t /= 1000.0;
        return [NSDate dateWithTimeIntervalSince1970:t];
    }
    if ([value isKindOfClass:NSString.class]) {
        NSTimeInterval t = [(NSString *)value doubleValue];
        if (t > 0) {
            if (t > 10000000000.0) t /= 1000.0;
            return [NSDate dateWithTimeIntervalSince1970:t];
        }
    }
    return [NSDate distantPast];
}

static NSDate * _Nullable PPNullableDateFromFirestoreValue(id value) {
    if (!value || [value isKindOfClass:NSNull.class]) return nil;
    if ([value isKindOfClass:NSDate.class]) return (NSDate *)value;
    if ([value isKindOfClass:FIRTimestamp.class]) return [(FIRTimestamp *)value dateValue];
    return nil;
}

static NSString *PPAccessoryTrimmedString(id value) {
    if ([value isKindOfClass:[NSNull class]] || value == nil) {
        return @"";
    }
    NSString *string = nil;
    if ([value isKindOfClass:[NSString class]]) {
        string = (NSString *)value;
    } else if ([value isKindOfClass:[NSNumber class]]) {
        string = [(NSNumber *)value stringValue];
    }
    return [string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
}

static NSString *PPAccessoryStringValueForKeys(NSDictionary *dict, NSArray<NSString *> *keys) {
    for (NSString *key in keys) {
        NSString *value = PPAccessoryTrimmedString(dict[key]);
        if (value.length > 0) {
            return value;
        }
    }
    return @"";
}

static NSNumber *PPAccessoryNumberValueForKeys(NSDictionary *dict, NSArray<NSString *> *keys) {
    static NSNumberFormatter *formatter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSNumberFormatter alloc] init];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.numberStyle = NSNumberFormatterDecimalStyle;
    });

    for (NSString *key in keys) {
        id value = dict[key];
        if ([value isKindOfClass:[NSNumber class]] && isfinite([value doubleValue])) {
            return value;
        }
        NSString *string = PPAccessoryTrimmedString(value);
        if (string.length > 0) {
            NSNumber *number = [formatter numberFromString:string];
            if (number && isfinite(number.doubleValue)) {
                return number;
            }
        }
    }
    return nil;
}

static NSInteger PPAccessoryInteger(id value) {
    NSNumber *number = PPAccessoryNumberValueForKeys(@{@"value": value ?: NSNull.null}, @[@"value"]);
    double candidate = number.doubleValue;
    // Firestore/JavaScript quantities must also fit the cross-platform safe range.
    if (!number || fabs(candidate) > 9007199254740991.0 || trunc(candidate) != candidate) return 0;
    return number.integerValue;
}

static BOOL PPAccessoryBool(id value) {
    if ([value isKindOfClass:NSNumber.class]) return isfinite([value doubleValue]) && [value boolValue];
    if ([value isKindOfClass:NSString.class]) return [value boolValue];
    return NO;
}

static NSArray<NSNumber *> *PPAccessoryIntegerArray(id value) {
    if (![value isKindOfClass:NSArray.class]) return @[];
    NSMutableOrderedSet<NSNumber *> *numbers = [NSMutableOrderedSet orderedSet];
    for (id candidate in value) {
        NSNumber *number = PPAccessoryNumberValueForKeys(@{@"value": candidate}, @[@"value"]);
        if (number && number.doubleValue >= 0 && number.doubleValue <= 9007199254740991.0 && trunc(number.doubleValue) == number.doubleValue) {
            [numbers addObject:@(number.integerValue)];
        }
    }
    return numbers.array;
}

static NSNumber * _Nullable PPAccessorySellingPriceValueForKeys(NSDictionary *dict, NSArray<NSString *> *keys) {
    for (NSString *key in keys) {
        NSNumber *candidate = PPAccessoryNumberValueForKeys(dict, @[key]);
        if (!candidate) continue;
        double value = candidate.doubleValue;
        if (isfinite(value) && value >= 0.0) {
            return candidate;
        }
    }
    return nil;
}

static NSArray<NSString *> *PPAccessoryStringArray(id value) {
    if (![value isKindOfClass:NSArray.class]) return @[];
    NSMutableArray<NSString *> *strings = [NSMutableArray array];
    for (id candidate in (NSArray *)value) {
        NSString *string = PPAccessoryTrimmedString(candidate);
        if (string.length > 0) [strings addObject:string];
    }
    return [strings copy];
}

static NSArray<NSDictionary *> *PPAccessoryDictionaryArray(id value) {
    if (![value isKindOfClass:NSArray.class]) return @[];
    NSMutableArray<NSDictionary *> *dictionaries = [NSMutableArray array];
    for (id candidate in (NSArray *)value) {
        if ([candidate isKindOfClass:NSDictionary.class]) {
            [dictionaries addObject:candidate];
        }
    }
    return [dictionaries copy];
}

static NSArray<NSDictionary *> *PPNormalizedImageMeta(NSArray<NSString *> *urls, NSArray<NSDictionary *> *meta) {
    NSMutableArray<NSDictionary *> *normalized = [NSMutableArray arrayWithCapacity:MAX(urls.count, meta.count)];
    if (meta.count > 0) {
        NSInteger imageIndex = 0;
        for (NSDictionary *source in meta) {
            if (![source isKindOfClass:NSDictionary.class]) continue;
            NSMutableDictionary *item = [source mutableCopy];
            NSString *mediaType = [PPAccessoryTrimmedString(item[@"media_type"] ?: item[@"mediaType"]) lowercaseString];
            if (mediaType.length == 0) mediaType = @"image";
            item[@"media_type"] = mediaType;
            NSString *url = PPAccessoryTrimmedString(item[@"url"]);
            if (url.length == 0 && [mediaType isEqualToString:@"video"]) url = PPAccessoryTrimmedString(item[@"video_url"]);
            if (url.length == 0 && ![mediaType isEqualToString:@"video"] && imageIndex < urls.count) url = PPAccessoryTrimmedString(urls[imageIndex]);
            if (![mediaType isEqualToString:@"video"]) imageIndex += 1;
            if (url.length == 0) continue;
            item[@"url"] = url;
            item[@"order"] = @(normalized.count);
            item[@"is_primary"] = @(normalized.count == 0);
            if ([mediaType isEqualToString:@"video"] && !item[@"video_url"]) item[@"video_url"] = url;
            [normalized addObject:[item copy]];
        }
        return [normalized copy];
    }

    for (NSString *rawURL in urls) {
        NSString *url = PPAccessoryTrimmedString(rawURL);
        if (url.length == 0) continue;
        [normalized addObject:@{
            @"media_type": @"image",
            @"url": url,
            @"order": @(normalized.count),
            @"is_primary": @(normalized.count == 0),
            @"width": @0,
            @"height": @0
        }];
    }
    return [normalized copy];
}

static NSArray<NSDictionary *> *PPImageItemsPayload(NSArray<NSString *> *urls, NSArray<NSDictionary *> *meta, NSString *blurHash) {
    NSMutableArray<NSDictionary *> *items = [NSMutableArray arrayWithCapacity:MAX(urls.count, meta.count)];
    NSInteger imageIndex = 0;
    for (NSDictionary *source in meta) {
        if (![source isKindOfClass:NSDictionary.class]) continue;
        NSMutableDictionary *item = [source mutableCopy];
        NSString *mediaType = [PPAccessoryTrimmedString(item[@"media_type"] ?: item[@"mediaType"]) lowercaseString];
        if (mediaType.length == 0) mediaType = @"image";
        item[@"media_type"] = mediaType;
        NSString *url = PPAccessoryTrimmedString(item[@"url"]);
        if (url.length == 0 && [mediaType isEqualToString:@"video"]) url = PPAccessoryTrimmedString(item[@"video_url"]);
        if (url.length == 0 && ![mediaType isEqualToString:@"video"] && imageIndex < urls.count) url = PPAccessoryTrimmedString(urls[imageIndex]);
        if (![mediaType isEqualToString:@"video"]) imageIndex += 1;
        if (url.length == 0) continue;
        item[@"url"] = url;
        item[@"order"] = @(items.count);
        item[@"is_primary"] = @(items.count == 0);
        if ([mediaType isEqualToString:@"video"] && !item[@"video_url"]) item[@"video_url"] = url;
        if (blurHash.length > 0 && ![mediaType isEqualToString:@"video"] && !item[@"blurHash"]) item[@"blurHash"] = blurHash;
        [items addObject:[item copy]];
    }

    if (items.count == 0) {
        for (NSString *rawURL in urls) {
            NSString *url = PPAccessoryTrimmedString(rawURL);
            if (url.length == 0) continue;
            NSMutableDictionary *item = [@{
                @"media_type": @"image",
                @"url": url,
                @"order": @(items.count),
                @"is_primary": @(items.count == 0),
                @"width": @0,
                @"height": @0
            } mutableCopy];
            if (blurHash.length > 0) item[@"blurHash"] = blurHash;
            [items addObject:[item copy]];
        }
    }
    return [items copy];
}

@implementation PetAccessory

@synthesize price = _price;
@synthesize hasResolvedSellingPrice = _hasResolvedSellingPrice;

- (instancetype)init {
    if (self = [super init]) {
        _name = @"";
        _nameEn = @"";
        _sku = @"";
        _barcode = @"";
        _costPrice = nil;
        _desc = @"";
        _descEn = @"";
        _price = @(0);
        _hasResolvedSellingPrice = NO;
        _ownerID = @"";
        _storeID = @"";
        _storeName = @"";
        _branchID = @"";
        _branchCode = @"";
        _imageURLsArray = @[];
        _relatedAccessories = @[];
        _createdAt = [NSDate date];
        _accessKindType = AccessTypeAccessory;
        _condition = AccessConditionsNew;
        _active = YES;
        _quantity = 0;
        _noStock = YES;
        _revision = 0;
        _searchTitle = @"";
    }
    return self;
}

- (void)setPrice:(NSNumber *)price {
    id candidate = price;
    if ([candidate isKindOfClass:NSNumber.class]) {
        double value = [(NSNumber *)candidate doubleValue];
        if (isfinite(value) && value >= 0.0) {
            _price = [(NSNumber *)candidate copy];
            _hasResolvedSellingPrice = YES;
            return;
        }
    }

    // Keep the Objective-C/Swift surface nonnull while retaining whether the
    // backend actually supplied a selling price. Never reinterpret unknown as
    // a real zero-price item.
    _price = @(0);
    _hasResolvedSellingPrice = NO;
}

- (NSDictionary *)toFirestoreDictionary {
    [self normalizeInventoryState];

    NSMutableDictionary *dict = [NSMutableDictionary dictionary];

    // Basic info
    if (self.name) dict[@"name"] = self.name;
    dict[@"searchTitle"] = [ArabicNormalizer normalize:self.name ?: @""];
    if (self.nameEn.length > 0) {
        dict[@"nameEn"] = self.nameEn;
        dict[@"name_en"] = self.nameEn;
    } else {
        dict[@"nameEn"] = [NSNull null];
        dict[@"name_en"] = [NSNull null];
    }
    dict[@"sku"] = self.sku.length > 0 ? self.sku : [NSNull null];
    dict[@"barcode"] = self.barcode.length > 0 ? self.barcode : [NSNull null];
    dict[@"costPrice"] = self.costPrice ?: [NSNull null];
    if (self.desc) dict[@"desc"] = self.desc;
    if (self.descEn.length > 0) {
        dict[@"descEn"] = self.descEn;
        dict[@"desc_en"] = self.descEn;
    } else {
        dict[@"descEn"] = [NSNull null];
        dict[@"desc_en"] = [NSNull null];
    }
    if (self.hasResolvedSellingPrice) dict[@"price"] = self.price;

    // Discount fields
    // The editor uses merge writes, so explicit nulls are required to clear a
    // discount that existed on the previous revision.
    dict[@"discountPercent"] = self.discountPercent ?: [NSNull null];
    dict[@"discountAmount"] = self.discountAmount ?: [NSNull null];
    if (self.weightText.length > 0) {
        dict[@"weightText"] = self.weightText;
    } else {
        dict[@"weightText"] = [NSNull null];
    }
    if (self.weight) {
        dict[@"weight"] = self.weight;
    } else {
        dict[@"weight"] = [NSNull null];
    }
    if (self.weightUnit.length > 0) {
        dict[@"weightUnit"] = self.weightUnit;
    } else {
        dict[@"weightUnit"] = [NSNull null];
    }
    if (self.size.length > 0) {
        dict[@"size"] = self.size;
    } else {
        dict[@"size"] = [NSNull null];
    }
    if (self.dimensionWidth) {
        dict[@"dimensionWidth"] = self.dimensionWidth;
    } else {
        dict[@"dimensionWidth"] = [NSNull null];
    }
    if (self.dimensionHeight) {
        dict[@"dimensionHeight"] = self.dimensionHeight;
    } else {
        dict[@"dimensionHeight"] = [NSNull null];
    }
    if (self.dimensionUnit.length > 0) {
        dict[@"dimensionUnit"] = self.dimensionUnit;
    } else {
        dict[@"dimensionUnit"] = [NSNull null];
    }

    // Images
    if (self.imageURLsArray) dict[@"imageURLsArray"] = self.imageURLsArray;
    NSArray<NSDictionary *> *normalizedMeta = PPNormalizedImageMeta(self.imageURLsArray ?: @[], self.imageMeta ?: @[]);
    if (normalizedMeta.count > 0) {
        dict[@"imageMeta"] = normalizedMeta;
        dict[@"imageItems"] = PPImageItemsPayload(self.imageURLsArray ?: @[], normalizedMeta, self.blurHash ?: @"");
    } else {
        dict[@"imageMeta"] = self.imageMeta ?: @[];
        dict[@"imageItems"] = @[];
    }
    dict[@"blurHash"] = self.blurHash ?: @"";

    // Categories
    dict[@"petMainCategoryID"] = @(self.petMainCategoryID);
    dict[@"petSubCategoryID"] = @(self.petSubCategoryID);
    if (self.petMainCategoryIDs.count > 0) {
        dict[@"petMainCategoryIDs"] = self.petMainCategoryIDs;
    } else if (self.petMainCategoryID > 0) {
        dict[@"petMainCategoryIDs"] = @[@(self.petMainCategoryID)];
    }
    if (self.petSubCategoryIDs.count > 0) {
        dict[@"petSubCategoryIDs"] = self.petSubCategoryIDs;
    } else if (self.petSubCategoryID > 0) {
        dict[@"petSubCategoryIDs"] = @[@(self.petSubCategoryID)];
    }
    dict[@"isAllCategories"] = @(self.isAllCategories);
    dict[@"isAllSubCategories"] = @(self.isAllSubCategories);
    if (self.AccessoryCategoryID.length > 0) {
        dict[@"AccessoryCategoryID"] = self.AccessoryCategoryID;
    } else {
        dict[@"AccessoryCategoryID"] = [NSNull null];
    }
    if (self.relatedAccessories) dict[@"relatedAccessories"] = self.relatedAccessories;
    dict[@"cityID"] = @(self.cityID);

    // Dates and ownership
    if (self.createdAt) {
        dict[@"createdAt"] = [FIRTimestamp timestampWithDate:self.createdAt];
    }
    if (self.expiryDate) {
        dict[@"expiryDate"] = [FIRTimestamp timestampWithDate:self.expiryDate];
    } else {
        dict[@"expiryDate"] = [NSNull null];
    }
    if (self.ownerID.length > 0) dict[@"ownerID"] = self.ownerID;
    if (self.branchID.length > 0) {
        dict[@"branchID"] = self.branchID;
        dict[@"branchId"] = self.branchID;
    } else if (self.storeID.length > 0 && ![self.storeID isEqualToString:@"main_store"]) {
        dict[@"branchID"] = self.storeID;
        dict[@"branchId"] = self.storeID;
    }
    if (self.branchCode.length > 0) dict[@"branchCode"] = self.branchCode;
    if (self.storeID.length > 0) dict[@"storeID"] = self.storeID;
    if (self.storeName.length > 0) dict[@"storeName"] = self.storeName;
    if (self.ownerType) dict[@"ownerType"] = self.ownerType;
    if (self.source) dict[@"source"] = self.source;
    if (self.inventoryTrackingPolicy.length > 0) dict[@"inventoryTrackingPolicy"] = self.inventoryTrackingPolicy;
    if (self.shelfLifeDays != nil) dict[@"shelfLifeDays"] = self.shelfLifeDays;
    if (self.guaranteedShelfLifeDays != nil) dict[@"guaranteedShelfLifeDays"] = self.guaranteedShelfLifeDays;
    if (self.expiryCutoffDays != nil) dict[@"expiryCutoffDays"] = self.expiryCutoffDays;
    // NOTE: Authoritative Cloud Function fields ('inventoryMode', 'inventorySchemaVersion',
    // 'reservedQuantity', etc.) MUST NOT be written by client direct Firestore writes.
    // Client claims on these keys are rejected fail-closed by firestore.rules
    // clientDoesNotClaimServerInventoryFields().

    // Enums
    dict[@"accessKindType"] = @(self.accessKindType);
    dict[@"condition"] = @(self.condition);

    // Stock and status
    dict[@"quantity"] = @([self normalizedQuantity]);
    dict[@"noStock"] = @(self.noStock);
    dict[@"active"] = @(self.active);
    dict[@"isNew"] = @(self.isNew);
    dict[@"hasOffer"] = @(self.hasOffer);
    dict[@"showInAppMarket"] = @(self.showInAppMarket);
    dict[@"isBlocked"] = @(self.isBlocked);
    dict[@"isDeleted"] = @(self.isDeleted);
    dict[@"isDisabled"] = @(self.isDisabled);

    // Calculate and include final price
    if (self.hasResolvedSellingPrice) {
        dict[@"finalPrice"] = [self calculateFinalPrice];
    }
    if (self.wholesalePrice != nil && [self.wholesalePrice doubleValue] > 0) {
        dict[@"wholesalePrice"] = self.wholesalePrice;
    }
    if (self.hasCommerceConfig) {
        dict[@"hasCommerceConfig"] = @(self.hasCommerceConfig);
    }

    // Add timestamps for Firestore
    dict[@"updatedAt"] = [FIRTimestamp timestampWithDate:[NSDate date]];

    return [dict copy];
}

- (NSNumber *)calculateFinalPrice {
    if (!self.hasResolvedSellingPrice || ![self.price isKindOfClass:NSNumber.class]) return @(0);

    double basePrice = [self.price doubleValue];
    if (!isfinite(basePrice) || basePrice < 0.0) return @(0);
    double finalPrice = basePrice;

    // Apply percentage discount first
    double discountPercent = [self.discountPercent isKindOfClass:NSNumber.class]
        ? self.discountPercent.doubleValue
        : 0.0;
    if (isfinite(discountPercent) && discountPercent > 0.0) {
        double discount = (basePrice * discountPercent) / 100.0;
        finalPrice = basePrice - discount;
    }

    // Apply absolute discount
    double discountAmount = [self.discountAmount isKindOfClass:NSNumber.class]
        ? self.discountAmount.doubleValue
        : 0.0;
    if (isfinite(discountAmount) && discountAmount > 0.0) {
        finalPrice = finalPrice - discountAmount;
    }
    
    // Ensure price doesn't go negative
    if (finalPrice < 0) finalPrice = 0;
    
    return @(finalPrice);
}

- (BOOL)belongsToVariantFamily {
    return self.productFamilyId.length > 0;
}

- (NSString *)catalogCategoryIdentifier {
    return self.AccessoryCategoryID;
}

- (NSString *)stockStatusText {
    NSInteger qty = [self normalizedQuantity];
    if (qty <= 0) {
        return kLang(@"Out of stock");
    } else if (qty <= 5) {
        return [NSString stringWithFormat:@"%@ %ld %@", kLang(@"Only"), (long)qty, kLang(@"leftInStock")];
    } else {
        return kLang(@"inStock");
    }
}

- (NSInteger)normalizedQuantity {
    return MAX(0, self.quantity);
}

- (void)normalizeInventoryState {
    self.quantity = [self normalizedQuantity];
    self.noStock = (self.quantity <= 0);

    if (self.accessKindType != AccessTypeAccessory &&
        self.accessKindType != AccessTypeFood &&
        self.accessKindType != AccessTypeLivePets &&
        self.accessKindType != AccessTypePetMedicine) {
        self.accessKindType = AccessTypeAccessory;
    }
    if (self.accessKindType == AccessTypeFood) {
        self.condition = AccessConditionsNew;
    } else if (self.condition != AccessConditionsNew && self.condition != AccessConditionsUsed) {
        self.condition = AccessConditionsNew;
    }
}

- (NSArray<PetImageItem *> *)imageItems {
    NSMutableArray *items = [NSMutableArray array];
    NSMutableSet<NSString *> *representedImageURLs = [NSMutableSet set];
    if (self.imageMeta.count > 0) {
        NSInteger imageIndex = 0;
        for (NSDictionary *rawMeta in self.imageMeta) {
            NSDictionary *meta = [rawMeta isKindOfClass:NSDictionary.class] ? rawMeta : nil;
            if (!meta) continue;
            NSString *mediaType = [PPAccessoryTrimmedString(meta[@"media_type"] ?: meta[@"mediaType"]) lowercaseString];
            BOOL isVideo = [mediaType isEqualToString:@"video"];
            NSMutableDictionary *normalizedMeta = [meta mutableCopy];
            NSString *url = PPAccessoryTrimmedString(meta[@"url"]);
            if (url.length == 0 && isVideo) url = PPAccessoryTrimmedString(meta[@"video_url"]);
            if (url.length == 0 && !isVideo && imageIndex < self.imageURLsArray.count) url = PPAccessoryTrimmedString(self.imageURLsArray[imageIndex]);
            if (!isVideo) imageIndex += 1;
            if (url.length == 0) continue;
            normalizedMeta[@"url"] = url;
            normalizedMeta[@"media_type"] = isVideo ? @"video" : @"image";
            if (isVideo && !normalizedMeta[@"video_url"]) normalizedMeta[@"video_url"] = url;
            PetImageItem *mediaItem = [PetImageItem itemWithMediaMetadata:normalizedMeta];
            if (mediaItem) {
                [items addObject:mediaItem];
                if (!isVideo) [representedImageURLs addObject:url];
            }
        }
    }

    NSMutableSet<NSString *> *mediaURLs = [NSMutableSet set];
    for (NSDictionary *meta in self.imageMeta) {
        for (NSString *key in @[@"url", @"video_url", @"thumbnail_url"]) {
            NSString *value = PPAccessoryTrimmedString(meta[key]);
            if (value.length > 0) [mediaURLs addObject:value];
        }
    }
    for (NSString *rawURL in self.imageURLsArray) {
        NSString *url = PPAccessoryTrimmedString(rawURL);
        if (url.length == 0 || [mediaURLs containsObject:url] || [representedImageURLs containsObject:url]) continue;
        PetImageItem *item = [[PetImageItem alloc] initWithURL:url width:0 height:0 blurHash:nil];
        [items addObject:item];
        [representedImageURLs addObject:url];
    }
    return [items copy];
}

- (NSNumber *)finalPrice {
    return [self calculateFinalPrice];
}

- (BOOL)isLivePet {
    return self.accessKindType == AccessTypeLivePet || self.accessKindType == AccessTypeLivePets;
}

- (BOOL)isFood {
    return self.accessKindType == AccessTypeFood;
}

- (BOOL)isPetMedicine {
    return self.accessKindType == AccessTypePetMedicine;
}

- (instancetype)initWithDictionary:(NSDictionary *)dict documentID:(NSString *)docID {
    if (self = [super init]) {
        dict = [dict isKindOfClass:NSDictionary.class] ? dict : @{};
        _accessoryID = [docID isKindOfClass:NSString.class] ? docID : @"";
        _name = PPAccessoryStringValueForKeys(dict, (@[@"name", @"title"]));
        _nameEn = PPAccessoryStringValueForKeys(dict, (@[@"nameEn", @"name_en", @"titleEn", @"title_en"]));
        _revision = MAX(0, PPAccessoryInteger(dict[@"revision"]));
        _sku = PPAccessoryStringValueForKeys(dict, (@[@"sku", @"SKU", @"itemSku"]));
        // `barcode` is declared in the header and written by -toFirestoreDictionary,
        // but had no read branch here, so a stored barcode never round-tripped into
        // the model: every read reset it to the empty string set in -init. That made
        // a scanned code invisible to the editor and to any colour-variant workflow
        // that depends on a per-variant barcode. Aliases mirror the `sku` precedent
        // above rather than inventing new server keys — the backend payload
        // allowlist recognises `barcode` only.
        _barcode = PPAccessoryStringValueForKeys(dict, (@[@"barcode", @"barCode", @"bar_code", @"itemBarcode"]));
        NSArray<NSString *> *costKeys = @[
            @"costPrice", @"cost_price", @"cost",
            @"buyPrice", @"buy_price",
            @"purchasePrice", @"purchase_price",
            @"initialCostPrice", @"initial_cost_price",
            @"unitCost", @"unit_cost"
        ];
        NSNumber *foundCost = PPAccessoryNumberValueForKeys(dict, costKeys);
        if (!foundCost) {
            NSDictionary *pricingDict = [dict[@"pricing"] isKindOfClass:NSDictionary.class] ? dict[@"pricing"] : nil;
            if (pricingDict) {
                foundCost = PPAccessoryNumberValueForKeys(pricingDict, @[@"costPrice", @"costPerBaseUnit", @"myCost", @"totalCost", @"cost"]);
            }
        }
        if (!foundCost) {
            NSDictionary *stockPurchaseDict = [dict[@"stockPurchase"] isKindOfClass:NSDictionary.class] ? dict[@"stockPurchase"] : nil;
            if (stockPurchaseDict) {
                foundCost = PPAccessoryNumberValueForKeys(stockPurchaseDict, @[@"costPrice", @"unitCost", @"initialCostPrice", @"cost"]);
            }
        }
        _costPrice = foundCost;
        _desc = PPAccessoryStringValueForKeys(dict, (@[@"desc", @"description"]));
        _descEn = PPAccessoryStringValueForKeys(dict, (@[@"descEn", @"descriptionEn", @"desc_en", @"description_en"]));

        // Individually tracked live-pet parent documents intentionally expose
        // a null aggregate price when no available unit has a selling price.
        // Prefer the base catalog price, then the server-derived display hint,
        // while preserving an explicit unresolved state when all are absent.
        NSNumber *basePrice = PPAccessorySellingPriceValueForKeys(dict, (@[@"price", @"sellPrice"]));
        NSNumber *projectedPrice = PPAccessorySellingPriceValueForKeys(dict, (@[@"finalPrice", @"availableUnitPriceMin"]));
        NSNumber *resolvedPrice = basePrice;
        if (!resolvedPrice || (resolvedPrice.doubleValue <= 0.0 && projectedPrice.doubleValue > 0.0)) {
            resolvedPrice = projectedPrice ?: resolvedPrice;
        }
        [self setPrice:resolvedPrice];
        _discountPercent = PPAccessoryNumberValueForKeys(dict, (@[@"discountPercent"]));
        _discountAmount = PPAccessoryNumberValueForKeys(dict, (@[@"discountAmount"]));
        NSNumber *rawWholesale = PPAccessoryNumberValueForKeys(dict, (@[@"wholesalePrice"]));
        if (rawWholesale != nil && isfinite([rawWholesale doubleValue]) && [rawWholesale doubleValue] > 0.0) {
            _wholesalePrice = rawWholesale;
        } else {
            NSNumber *minorWholesale = PPAccessoryNumberValueForKeys(dict, (@[@"wholesalePriceMinor"]));
            if (minorWholesale != nil && isfinite([minorWholesale doubleValue]) && [minorWholesale doubleValue] > 0.0) {
                _wholesalePrice = @([minorWholesale doubleValue] / 100.0);
            } else {
                _wholesalePrice = nil;
            }
        }
        _hasCommerceConfig = PPAccessoryBool(dict[@"hasCommerceConfig"]);
        _quantityGroups = PPAccessoryDictionaryArray(dict[@"quantityGroups"]);
        _weightText = PPAccessoryStringValueForKeys(dict, (@[
            @"weightText",
            @"weightLabel",
            @"packageWeightText",
            @"netWeightText",
            @"itemWeightText"
        ]));
        _weight = PPAccessoryNumberValueForKeys(dict, (@[
            @"weight",
            @"packageWeight",
            @"netWeight",
            @"itemWeight",
            @"unitWeight"
        ]));
        _weightUnit = PPAccessoryStringValueForKeys(dict, (@[
            @"weightUnit",
            @"unit",
            @"packageUnit",
            @"measurementUnit",
            @"weight_unit"
        ]));
        _size = PPAccessoryStringValueForKeys(dict, (@[
            @"size",
            @"itemSize",
            @"accessorySize"
        ]));
        _dimensionWidth = PPAccessoryNumberValueForKeys(dict, (@[
            @"dimensionWidth",
            @"dimensionsWidth",
            @"width"
        ]));
        _dimensionHeight = PPAccessoryNumberValueForKeys(dict, (@[
            @"dimensionHeight",
            @"dimensionsHeight",
            @"height"
        ]));
        _dimensionUnit = PPAccessoryStringValueForKeys(dict, (@[
            @"dimensionUnit",
            @"dimensionsUnit",
            @"sizeUnit"
        ]));
        _imageURLsArray = PPAccessoryStringArray(dict[@"imageURLsArray"]);
        _imageMeta = PPAccessoryDictionaryArray(dict[@"imageMeta"]);
        NSArray *imageItemsPayload = PPAccessoryDictionaryArray(dict[@"imageItems"]);
        if (_imageURLsArray.count == 0 && imageItemsPayload.count > 0) {
            NSMutableArray<NSString *> *urls = [NSMutableArray arrayWithCapacity:imageItemsPayload.count];
            for (NSDictionary *item in imageItemsPayload) {
                if (![item isKindOfClass:NSDictionary.class]) continue;
                NSString *url = [item[@"url"] isKindOfClass:NSString.class] ? item[@"url"] : @"";
                if (url.length > 0) [urls addObject:url];
            }
            _imageURLsArray = [urls copy];
        }
        if (_imageURLsArray.count == 0) {
            NSMutableArray<NSString *> *fallbackURLs = [NSMutableArray array];

            // 1. Array of images (strings or dicts)
            if ([dict[@"images"] isKindOfClass:NSArray.class]) {
                for (id item in dict[@"images"]) {
                    if ([item isKindOfClass:NSString.class]) {
                        NSString *trimmed = [(NSString *)item stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                        if (trimmed.length > 0 && ![fallbackURLs containsObject:trimmed]) {
                            [fallbackURLs addObject:trimmed];
                        }
                    } else if ([item isKindOfClass:NSDictionary.class]) {
                        NSString *url = [item[@"url"] isKindOfClass:NSString.class] ? item[@"url"] : ([item[@"image"] isKindOfClass:NSString.class] ? item[@"image"] : nil);
                        if (url.length > 0 && ![fallbackURLs containsObject:url]) {
                            [fallbackURLs addObject:url];
                        }
                    }
                }
            }

            // 2. Single image keys
            NSArray<NSString *> *singleKeys = @[@"imageUrl", @"imageURL", @"image", @"photoUrl", @"photoURL", @"coverImage", @"thumbnail", @"thumbnailUrl"];
            for (NSString *key in singleKeys) {
                id val = dict[key];
                if ([val isKindOfClass:NSString.class]) {
                    NSString *trimmed = [(NSString *)val stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    if (trimmed.length > 0 && ![fallbackURLs containsObject:trimmed]) {
                        [fallbackURLs addObject:trimmed];
                    }
                }
            }

            // 3. Array keys: photos, mediaURLs, media
            NSArray<NSString *> *arrayKeys = @[@"photos", @"mediaURLs", @"media"];
            for (NSString *key in arrayKeys) {
                if ([dict[key] isKindOfClass:NSArray.class]) {
                    for (id item in dict[key]) {
                        if ([item isKindOfClass:NSString.class]) {
                            NSString *trimmed = [(NSString *)item stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                            if (trimmed.length > 0 && ![fallbackURLs containsObject:trimmed]) {
                                [fallbackURLs addObject:trimmed];
                            }
                        }
                    }
                }
            }

            // 4. Live pet units array (extract unit photos/media)
            if ([dict[@"units"] isKindOfClass:NSArray.class]) {
                for (id unitObj in dict[@"units"]) {
                    if (![unitObj isKindOfClass:NSDictionary.class]) continue;
                    NSDictionary *uDict = (NSDictionary *)unitObj;
                    if ([uDict[@"mediaURLs"] isKindOfClass:NSArray.class]) {
                        for (id uItem in uDict[@"mediaURLs"]) {
                            if ([uItem isKindOfClass:NSString.class]) {
                                NSString *trimmed = [(NSString *)uItem stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                                if (trimmed.length > 0 && ![fallbackURLs containsObject:trimmed]) {
                                    [fallbackURLs addObject:trimmed];
                                }
                            }
                        }
                    }
                    if ([uDict[@"imageURLsArray"] isKindOfClass:NSArray.class]) {
                        for (id uItem in uDict[@"imageURLsArray"]) {
                            if ([uItem isKindOfClass:NSString.class]) {
                                NSString *trimmed = [(NSString *)uItem stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                                if (trimmed.length > 0 && ![fallbackURLs containsObject:trimmed]) {
                                    [fallbackURLs addObject:trimmed];
                                }
                            }
                        }
                    }
                    for (NSString *uKey in @[@"photoUrl", @"photoURL", @"imageUrl", @"imageURL", @"image"]) {
                        id uVal = uDict[uKey];
                        if ([uVal isKindOfClass:NSString.class]) {
                            NSString *trimmed = [(NSString *)uVal stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                            if (trimmed.length > 0 && ![fallbackURLs containsObject:trimmed]) {
                                [fallbackURLs addObject:trimmed];
                            }
                        }
                    }
                }
            }

            if (fallbackURLs.count > 0) {
                _imageURLsArray = [fallbackURLs copy];
            }
        }
        if ((_imageMeta == nil || _imageMeta.count == 0) && imageItemsPayload.count > 0) {
            NSMutableArray<NSDictionary *> *meta = [NSMutableArray arrayWithCapacity:imageItemsPayload.count];
            for (NSDictionary *item in imageItemsPayload) {
                if (![item isKindOfClass:NSDictionary.class]) continue;
                NSString *url = [item[@"url"] isKindOfClass:NSString.class] ? item[@"url"] : @"";
                id widthValue = item[@"width"];
                id heightValue = item[@"height"];
                CGFloat width = [widthValue respondsToSelector:@selector(doubleValue)] ? [widthValue doubleValue] : 0.0;
                CGFloat height = [heightValue respondsToSelector:@selector(doubleValue)] ? [heightValue doubleValue] : 0.0;
                [meta addObject:@{
                    @"url": url,
                    @"width": @(MAX(0.0, width)),
                    @"height": @(MAX(0.0, height))
                }];
            }
            _imageMeta = [meta copy];
        }
        _petMainCategoryID = PPAccessoryInteger(dict[@"petMainCategoryID"]);
        _petSubCategoryID = PPAccessoryInteger(dict[@"petSubCategoryID"]);
        _petMainCategoryIDs = PPAccessoryIntegerArray(dict[@"petMainCategoryIDs"]);
        _petSubCategoryIDs = PPAccessoryIntegerArray(dict[@"petSubCategoryIDs"]);
        _isAllCategories = PPAccessoryBool(dict[@"isAllCategories"]);
        _isAllSubCategories = PPAccessoryBool(dict[@"isAllSubCategories"]);

        if (_petMainCategoryIDs.count == 0 && _petMainCategoryID > 0) {
            _petMainCategoryIDs = @[@(_petMainCategoryID)];
        } else if (_petMainCategoryID <= 0 && _petMainCategoryIDs.count > 0) {
            _petMainCategoryID = [_petMainCategoryIDs.firstObject integerValue];
        }
        if (_petSubCategoryIDs.count == 0 && _petSubCategoryID > 0) {
            _petSubCategoryIDs = @[@(_petSubCategoryID)];
        } else if (_petSubCategoryID <= 0 && _petSubCategoryIDs.count > 0) {
            _petSubCategoryID = [_petSubCategoryIDs.firstObject integerValue];
        }
        _AccessoryCategoryID = PPAccessoryStringValueForKeys(dict, (@[@"AccessoryCategoryID", @"accessoryCategoryID", @"accessoryCategory", @"AccessoryCategory"]));
        _relatedAccessories = PPAccessoryStringArray(dict[@"relatedAccessories"]);
        _cityID = PPAccessoryInteger(dict[@"cityID"]);
        
        id rawCreated = dict[@"createdAt"] ?: dict[@"created_at"] ?: dict[@"timestamp"] ?: dict[@"date"] ?: dict[@"updatedAt"];
        _createdAt = PPDateFromFirestoreValue(rawCreated);
        _expiryDate = PPNullableDateFromFirestoreValue(dict[@"expiryDate"]);

        _ownerID = PPAccessoryStringValueForKeys(dict, (@[@"ownerID"]));
        _branchID = PPAccessoryStringValueForKeys(dict, (@[@"branchID", @"branchId", @"branch_id"]));
        _branchCode = PPAccessoryStringValueForKeys(dict, (@[@"branchCode", @"branch_code"]));
        _storeID = PPAccessoryStringValueForKeys(dict, (@[@"storeID", @"storeId"]));
        _storeName = PPAccessoryStringValueForKeys(dict, (@[@"storeName", @"branchName"]));

        if (_branchID.length == 0 && _storeID.length > 0 && ![_storeID isEqualToString:@"main_store"]) {
            _branchID = _storeID;
        }
        if (_storeID.length == 0 && _branchID.length > 0) {
            _storeID = _branchID;
        }
        _ownerType = [dict[@"ownerType"] isKindOfClass:NSString.class] ? dict[@"ownerType"] : nil;
        _source = [dict[@"source"] isKindOfClass:NSString.class] ? dict[@"source"] : nil;
        _inventoryMode = [dict[@"inventoryMode"] isKindOfClass:NSString.class]
            ? [dict[@"inventoryMode"] uppercaseString]
            : nil;
        _inventoryTrackingPolicy = [dict[@"inventoryTrackingPolicy"] isKindOfClass:NSString.class]
            ? [dict[@"inventoryTrackingPolicy"] lowercaseString]
            : nil;
        _shelfLifeDays = PPAccessoryNumberValueForKeys(dict, (@[@"shelfLifeDays", @"shelf_life_days"]));
        _guaranteedShelfLifeDays = PPAccessoryNumberValueForKeys(dict, (@[@"guaranteedShelfLifeDays", @"guaranteed_shelf_life_days"]));
        _expiryCutoffDays = PPAccessoryNumberValueForKeys(dict, (@[@"expiryCutoffDays", @"expiry_cutoff_days"]));
        _inventorySchemaVersion = PPAccessoryInteger(dict[@"inventorySchemaVersion"]);
        _standardSellingPrice = PPAccessorySellingPriceValueForKeys(dict, (@[@"standardSellingPrice"]));
        _reservedQuantity = MAX(0, PPAccessoryInteger(dict[@"reservedQuantity"]));
        _isArchived = PPAccessoryBool(dict[@"isArchived"]);
        _blurHash = PPAccessoryTrimmedString(dict[@"blurHash"]);

        // Colour-variant identity. Server-owned: parsed for display and editing
        // context only, never written back from this model.
        _productFamilyId = PPAccessoryStringValueForKeys(dict, (@[@"productFamilyId"]));
        _variantSchemaVersion = PPAccessoryInteger(dict[@"variantSchemaVersion"]);
        _isVariant = PPAccessoryBool(dict[@"isVariant"]);
        _isDefaultVariant = PPAccessoryBool(dict[@"isDefaultVariant"]);
        _variantSortOrder = MAX(0, PPAccessoryInteger(dict[@"variantSortOrder"]));
        _variantColorDictionary = ({
            NSDictionary *attributes = [dict[@"variantAttributes"] isKindOfClass:NSDictionary.class]
                ? dict[@"variantAttributes"]
                : nil;
            NSDictionary *color = [attributes[@"color"] isKindOfClass:NSDictionary.class]
                ? attributes[@"color"]
                : nil;
            color ? [color copy] : nil;
        });
        _selectedOptions = [dict[@"selectedOptions"] isKindOfClass:NSDictionary.class]
            ? [dict[@"selectedOptions"] copy]
            : nil;
        _selectedOptionsSnapshot = [dict[@"selectedOptionsSnapshot"] isKindOfClass:NSArray.class]
            ? [dict[@"selectedOptionsSnapshot"] copy]
            : nil;
        _variantCombinationKey = PPAccessoryStringValueForKeys(dict, (@[@"variantCombinationKey"]));
        _variantAxis = PPAccessoryStringValueForKeys(dict, (@[@"variantAxis"]));
        
        _accessKindType = ({
            NSInteger rawKind = PPAccessoryInteger(dict[@"accessKindType"]);
            if (rawKind == 0 && dict[@"type"] != nil) {
                rawKind = PPAccessoryInteger(dict[@"type"]);
            }
            AccessKindType parsed;
            switch (rawKind) {
                case AccessTypeFood:     parsed = AccessTypeFood;     break;
                case AccessTypeLivePet:  parsed = AccessTypeLivePet;  break;
                case AccessTypePetMedicine: parsed = AccessTypePetMedicine; break;
                default:                 parsed = AccessTypeAccessory; break;
            }
            if (parsed == AccessTypeAccessory) {
                NSString *productType = dict[@"product_type"] ?: dict[@"productType"];
                if ([productType isKindOfClass:[NSString class]] &&
                    ([productType caseInsensitiveCompare:@"live"] == NSOrderedSame ||
                     [productType caseInsensitiveCompare:@"live_pet"] == NSOrderedSame ||
                     [productType caseInsensitiveCompare:@"livepet"] == NSOrderedSame)) {
                    parsed = AccessTypeLivePet;
                } else if (PPAccessoryBool(dict[@"isLivePet"])) {
                    parsed = AccessTypeLivePet;
                } else {
                    NSString *category = dict[@"category"];
                    if ([category isKindOfClass:[NSString class]] &&
                        [category caseInsensitiveCompare:@"Live Pets"] == NSOrderedSame) {
                        parsed = AccessTypeLivePet;
                    }
                }
            }
            parsed;
        });
        
        _condition = PPAccessoryInteger(dict[@"condition"]);
        _isNew = PPAccessoryBool(dict[@"isNew"]);
        
        if (_condition == AccessConditionsUsed || !_isNew) {
            _condition = AccessConditionsUsed;
            _isNew = NO;
        } else {
            _condition = AccessConditionsNew;
            _isNew = YES;
        }
        
        _hasOffer = PPAccessoryBool(dict[@"hasOffer"]);
        _showInAppMarket = PPAccessoryBool(dict[@"showInAppMarket"]);
        _isBlocked = PPAccessoryBool(dict[@"isBlocked"]);
        _isDeleted = PPAccessoryBool(dict[@"isDeleted"]) || PPAccessoryBool(dict[@"is_deleted"]) || PPAccessoryBool(dict[@"deleted"]);
        _isDisabled = PPAccessoryBool(dict[@"isDisabled"]);
        _active = dict[@"active"] == nil ? YES : PPAccessoryBool(dict[@"active"]);

        _quantity = MAX(0, PPAccessoryInteger(dict[@"quantity"]));
        if ([dict[@"noStock"] isKindOfClass:NSNumber.class] || [dict[@"noStock"] isKindOfClass:NSString.class]) {
            _noStock = PPAccessoryBool(dict[@"noStock"]);
        } else {
            _noStock = (_quantity <= 0);
        }
        
        _searchTitle = PPAccessoryStringValueForKeys(dict, (@[@"searchTitle"]));
        if (_searchTitle.length == 0) {
            _searchTitle = [ArabicNormalizer normalize:_name ?: @""] ?: @"";
        }
        [self normalizeInventoryState];
    }
    return self;
}

+ (instancetype)deepCopyFrom:(PetAccessory *)source {
    PetAccessory *copy = [[PetAccessory alloc] init];
    copy.accessoryID = [source.accessoryID copy];
    copy.name = [source.name copy];
    copy.nameEn = [source.nameEn copy];
    copy.revision = source.revision;
    copy.sku = [source.sku copy];
    copy.barcode = [source.barcode copy];
    // Colour-variant identity travels with the copy so the editor keeps its
    // family context while mutating a draft. It is still never serialized.
    copy.productFamilyId = [source.productFamilyId copy];
    copy.variantSchemaVersion = source.variantSchemaVersion;
    copy.isVariant = source.isVariant;
    copy.isDefaultVariant = source.isDefaultVariant;
    copy.variantSortOrder = source.variantSortOrder;
    copy.variantColorDictionary = [source.variantColorDictionary copy];
    copy.selectedOptions = [source.selectedOptions copy];
    copy.selectedOptionsSnapshot = [source.selectedOptionsSnapshot copy];
    copy.variantCombinationKey = [source.variantCombinationKey copy];
    copy.variantAxis = [source.variantAxis copy];
    copy.costPrice = [source.costPrice copy];
    if (source.hasResolvedSellingPrice) {
        copy.price = [source.price copy];
    }
    copy.discountPercent = [source.discountPercent copy];
    copy.discountAmount = [source.discountAmount copy];
    // Commerce pricing must survive the copy: POS freezes the cart line with
    // `deepCopyFrom:`, and `pos_allQuantityGroups`/`pos_defaultWholesaleGroup`
    // resolve wholesale pricing from these. Omitting them silently priced a
    // frozen line at retail even when a wholesale group applied.
    copy.wholesalePrice = [source.wholesalePrice copy];
    copy.hasCommerceConfig = source.hasCommerceConfig;
    copy.quantityGroups = [source.quantityGroups copy];
    copy.weightText = [source.weightText copy];
    copy.weight = [source.weight copy];
    copy.weightUnit = [source.weightUnit copy];
    copy.size = [source.size copy];
    copy.dimensionWidth = [source.dimensionWidth copy];
    copy.dimensionHeight = [source.dimensionHeight copy];
    copy.dimensionUnit = [source.dimensionUnit copy];
    copy.desc = [source.desc copy];
    copy.descEn = [source.descEn copy];
    copy.blurHash = [source.blurHash copy];
    copy.petMainCategoryID = source.petMainCategoryID;
    copy.petSubCategoryID = source.petSubCategoryID;
    copy.petMainCategoryIDs = [source.petMainCategoryIDs copy];
    copy.petSubCategoryIDs = [source.petSubCategoryIDs copy];
    copy.isAllCategories = source.isAllCategories;
    copy.isAllSubCategories = source.isAllSubCategories;
    copy.AccessoryCategoryID = [source.AccessoryCategoryID copy];
    copy.relatedAccessories = [source.relatedAccessories copy];
    copy.cityID = source.cityID;
    copy.condition = source.condition;
    copy.accessKindType = source.accessKindType;
    copy.imageURLsArray = [source.imageURLsArray copy];
    copy.imageMeta = [source.imageMeta copy];
    copy.ownerID = [source.ownerID copy];
    copy.storeID = [source.storeID copy];
    copy.storeName = [source.storeName copy];
    copy.branchID = [source.branchID copy];
    copy.branchCode = [source.branchCode copy];
    copy.ownerType = [source.ownerType copy];
    copy.source = [source.source copy];
    copy.inventoryMode = [source.inventoryMode copy];
    copy.inventoryTrackingPolicy = [source.inventoryTrackingPolicy copy];
    copy.shelfLifeDays = [source.shelfLifeDays copy];
    copy.guaranteedShelfLifeDays = [source.guaranteedShelfLifeDays copy];
    copy.expiryCutoffDays = [source.expiryCutoffDays copy];
    copy.inventorySchemaVersion = source.inventorySchemaVersion;
    copy.standardSellingPrice = source.standardSellingPrice;
    copy.reservedQuantity = source.reservedQuantity;
    copy.isArchived = source.isArchived;
    copy.createdAt = [source.createdAt copy];
    copy.expiryDate = [source.expiryDate copy];
    copy.quantity = source.quantity;
    copy.isNew = source.isNew;
    copy.hasOffer = source.hasOffer;
    copy.showInAppMarket = source.showInAppMarket;
    copy.isBlocked = source.isBlocked;
    copy.isDeleted = source.isDeleted;
    copy.isDisabled = source.isDisabled;
    copy.active = source.active;
    copy.noStock = source.noStock;
    [copy normalizeInventoryState];
    return copy;
}

#pragma mark - Sharing

+ (void)sharePetAccessory:(PetAccessory *)accessory fromViewController:(UIViewController *)vc {
    [self sharePetAccessory:accessory fromViewController:vc sourceView:nil];
}

+ (void)sharePetAccessory:(PetAccessory *)accessory
        fromViewController:(UIViewController *)vc
                sourceView:(nullable UIView *)sourceView {
    
    NSString *message = [self shareMessageForAccessory:accessory];
    NSMutableArray *items = [NSMutableArray arrayWithObject:message];
    
    NSURL *imageURL = [self firstImageURLForAccessory:accessory];
    if (imageURL) {
        [items addObject:imageURL];
    }
    
    UIActivityViewController *activityVC = [[UIActivityViewController alloc]
                                            initWithActivityItems:items
                                            applicationActivities:nil];
    
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
        activityVC.popoverPresentationController.sourceView = sourceView ?: vc.view;
        if (sourceView) {
            activityVC.popoverPresentationController.sourceRect = sourceView.bounds;
        } else {
            activityVC.popoverPresentationController.sourceRect = CGRectMake(
                vc.view.bounds.size.width / 2,
                vc.view.bounds.size.height / 2,
                1, 1
            );
        }
    }
    
    [PPFunc presentSheetFrom:[self pp_topViewController]
                     sheetVC:activityVC
                 detentStyle:PPSheetDetentStyleMediumOnly];
}

- (UIViewController *)topViewController {
    return [PetAccessory pp_topViewController];
}

- (UIViewController *)topViewController:(UIViewController *)rootViewController {
    return [PetAccessory pp_topViewControllerFromRoot:rootViewController];
}

+ (UIViewController *)pp_topViewController {
    UIWindow *keyWindow = nil;
    if (@available(iOS 13.0, *)) {
        NSSet *connectedScenes = [UIApplication sharedApplication].connectedScenes;
        for (UIScene *scene in connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) { continue; }
            UIWindowScene *windowScene = (UIWindowScene *)scene;
            for (UIWindow *window in windowScene.windows) {
                if (window.isKeyWindow) { keyWindow = window; break; }
            }
            if (keyWindow) { break; }
        }
    } else {
        keyWindow = [UIApplication sharedApplication].keyWindow;
    }
    return [self pp_topViewControllerFromRoot:keyWindow.rootViewController];
}

+ (UIViewController *)pp_topViewControllerFromRoot:(UIViewController *)rootViewController {
    if ([rootViewController isKindOfClass:[UINavigationController class]]) {
        UINavigationController *navigationController = (UINavigationController *)rootViewController;
        return [self pp_topViewControllerFromRoot:[navigationController.viewControllers lastObject]];
    }
    if ([rootViewController isKindOfClass:[UITabBarController class]]) {
        UITabBarController *tabController = (UITabBarController *)rootViewController;
        return [self pp_topViewControllerFromRoot:tabController.selectedViewController];
    }
    if (rootViewController.presentedViewController) {
        return [self pp_topViewControllerFromRoot:rootViewController.presentedViewController];
    }
    return rootViewController;
}

#pragma mark - Share Content Generation

+ (NSString *)shareMessageForAccessory:(PetAccessory *)accessory {
    NSMutableString *message = [NSMutableString string];
    [message appendFormat:@"%@\n\n", kLang(@"Check out this pet accessory!")];
    
    if (accessory.name.length > 0) {
        [message appendFormat:@"%@: %@\n", kLang(@"Name"), accessory.name];
    }
    if (accessory.desc.length > 0) {
        NSString *shortDesc = accessory.desc;
        if (shortDesc.length > 100) {
            shortDesc = [[shortDesc substringToIndex:100] stringByAppendingString:@"..."];
        }
        [message appendFormat:@"%@: %@\n", kLang(@"Description"), shortDesc];
    }
    if (accessory.petMainCategoryID > 0) {
        NSString *mainCategoryName = [MainKindsModel kindNameForID:accessory.petMainCategoryID];
        if (mainCategoryName) {
            [message appendFormat:@"%@: %@\n", kLang(@"Category"), mainCategoryName];
        }
    }
    if (accessory.petSubCategoryID > 0) {
        NSArray *subKinds = [MKM getSubKindArray:accessory.petMainCategoryID];
        NSString *subCategoryName = [SubKindModel getSubKindName:accessory.petSubCategoryID
                                                   subKindsArrayLocal:subKinds];
        if (subCategoryName) {
            [message appendFormat:@"%@: %@\n", kLang(@"Subcategory"), subCategoryName];
        }
    }
    if (accessory.finalPrice) {
        NSString *priceString = [self formattedPrice:accessory.finalPrice
                                           originalPrice:accessory.price
                                         discountPercent:accessory.discountPercent];
        [message appendFormat:@"%@: %@\n", kLang(@"Price"), priceString];
    }
    NSString *conditionText = [self conditionTextForAccessory:accessory];
    if (conditionText) {
        [message appendFormat:@"%@: %@\n", kLang(@"Condition"), conditionText];
    }
    NSString *stockText = [accessory stockStatusText];
    if (stockText) {
        [message appendFormat:@"%@: %@\n", kLang(@"Availability"), stockText];
    }
    NSString *typeText = [self typeTextForAccessory:accessory];
    if (typeText) {
        [message appendFormat:@"%@: %@", kLang(@"Type"), typeText];
    }
    return [message copy];
}

+ (NSString *)formattedPrice:(NSNumber *)finalPrice
               originalPrice:(NSNumber *)originalPrice
             discountPercent:(NSNumber *)discountPercent {
    if (discountPercent && discountPercent.floatValue > 0) {
        return [NSString stringWithFormat:@"%@ (Was %@, %@%% off)",
                [self formatCurrency:finalPrice],
                [self formatCurrency:originalPrice],
                discountPercent];
    } else {
        return [self formatCurrency:finalPrice];
    }
}

+ (NSString *)formatCurrency:(NSNumber *)amount {
    if (!amount) return [NSString stringWithFormat:@"0 %@", kLang(@"QAR")];
    return [NSString stringWithFormat:@"%@ %@", amount, kLang(@"QAR")];
}

+ (NSString *)conditionTextForAccessory:(PetAccessory *)accessory {
    switch (accessory.condition) {
        case AccessConditionsNew:
            return kLang(@"New");
        case AccessConditionsUsed:
            return kLang(@"Used");
        case AccessConditionsNone:
        default:
            return kLang(@"Not specified");
    }
}

+ (NSString *)typeTextForAccessory:(PetAccessory *)accessory {
    switch (accessory.accessKindType) {
        case AccessTypeAccessory:
            return kLang(@"Accessory");
        case AccessTypeFood:
            return kLang(@"Food");
        case AccessTypeLivePets:
            return kLang(@"Live pets");
        default:
            return kLang(@"Unknown");
    }
}

+ (nullable NSURL *)firstImageURLForAccessory:(PetAccessory *)accessory {
    if (accessory == nil) return nil;
    if (accessory.imageURLsArray.count > 0) {
        for (id candidate in accessory.imageURLsArray) {
            if ([candidate isKindOfClass:NSURL.class]) {
                return (NSURL *)candidate;
            } else if ([candidate isKindOfClass:NSString.class]) {
                NSString *trimmed = [(NSString *)candidate stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (trimmed.length > 0) {
                    NSURL *url = [NSURL URLWithString:trimmed];
                    if (url == nil) {
                        NSString *encoded = [trimmed stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
                        if (encoded.length > 0) {
                            url = [NSURL URLWithString:encoded];
                        }
                    }
                    if (url != nil) {
                        return url;
                    }
                }
            }
        }
    }
    return nil;
}

- (void)shareFromViewController:(UIViewController *)vc {
    [PetAccessory sharePetAccessory:self fromViewController:vc];
}

- (void)shareFromViewController:(UIViewController *)vc sourceView:(nullable UIView *)sourceView {
    [PetAccessory sharePetAccessory:self fromViewController:vc sourceView:sourceView];
}

+ (void)copyToClipboard:(PetAccessory *)accessory {
    NSString *message = [self shareMessageForAccessory:accessory];
    [UIPasteboard generalPasteboard].string = message;
}

#pragma mark - Branch Resolution

- (NSString *)resolvedBranchID {
    if (self.branchID.length > 0) return self.branchID;
    if (self.storeID.length > 0) return self.storeID;
    return @"";
}

- (NSString *)resolvedBranchName {
    NSString *bID = [self resolvedBranchID];
    if (bID.length > 0 && ![bID isEqualToString:@"main_store"]) {
        PPBranchModel *branch = [[PPBranchContextManager sharedManager] branchWithID:bID];
        if (branch) {
            return [branch localizedName];
        }
    }
    if (self.storeName.length > 0 &&
        ![self.storeName isEqualToString:@"المتجر الرئيسي"] &&
        ![self.storeName caseInsensitiveCompare:@"main store"] == NSOrderedSame) {
        return self.storeName;
    }
    if (self.branchCode.length > 0) {
        return self.branchCode;
    }
    return [Language isRTL] ? @"المتجر الرئيسي" : @"Main Store";
}

#pragma mark - Category Helpers

- (NSString *)accessoryCategoryName {
    if (self.AccessoryCategoryID.length > 0) {
        MainKindsModel *model = [MainKindsModel mainKindModelForID:self.petMainCategoryID];
        PPAccessoryCategoryModel *cat = [model accessoryCategoryForID:self.AccessoryCategoryID];
        if (!cat) {
            NSArray<PPAccessoryCategoryModel *> *canonical = [MainKindsModel canonicalAccessoryCategoriesForMainKindID:self.petMainCategoryID];
            for (PPAccessoryCategoryModel *c in canonical) {
                if ([c.categoryID isEqualToString:self.AccessoryCategoryID] || [c.documentID isEqualToString:self.AccessoryCategoryID]) {
                    cat = c;
                    break;
                }
            }
        }
        if (cat) {
            NSString *disp = [cat displayName];
            if (disp.length > 0) return disp;
        }
        return self.AccessoryCategoryID;
    }
    if (self.petMainCategoryID > 0) {
        NSString *name = [MainKindsModel kindNameForID:self.petMainCategoryID];
        if (name.length > 0) return name;
    }
    return self.storeName ?: @"";
}

- (NSString *)category {
    return [self accessoryCategoryName];
}

@end
