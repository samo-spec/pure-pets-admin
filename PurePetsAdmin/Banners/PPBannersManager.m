//
//  PPBannersManager 2.h
//  Pure Pets
//
//  Created by Mohammed Ahmed on 09/09/2025.
//


// PPBannersManager.m

#import "PPBannersManager.h"
#import "MainBannerModel.h"
@import Firebase;
@import FirebaseAuth;
@import FirebaseMessaging;
@import FirebaseAuth;
@class MainBannerModel;
@import Firebase;
@import FirebaseAuth;
@interface PPBannersManager ()
@property (nonatomic, strong) FIRFirestore *db;
@property (nonatomic, strong) id<FIRListenerRegistration> bannersListener;
@property (nonatomic, copy, readwrite) NSArray<MainBannerModel *> *bannerGroups;
@end

@implementation PPBannersManager

+ (instancetype)sharedManager {
    static PPBannersManager *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[PPBannersManager alloc] initPrivate];
    });
    return instance;
}

// Private initializer for singleton.
- (instancetype)initPrivate {
    if (self = [super init]) {
        _db = [FIRFirestore firestore];
        _bannerGroups = @[];
    }
    return self;
}

// Prevent direct init/use of new for singleton.
- (instancetype)init {
    @throw [NSException exceptionWithName:@"Singleton"
                                   reason:@"Use +[PPBannersManager sharedManager] to get the singleton instance."
                                 userInfo:nil];
    return nil;
}

- (void)startListeningForBannersWithCompletion:(void (^)(NSArray<MainBannerModel *> * _Nullable, NSError * _Nullable))completion {
    // Remove existing listener
    [self stopListening];
    __weak typeof(self) weakSelf = self;
    
    // Optional: order by something (e.g. creation time) — omit if not available
    FIRCollectionReference *collection = [self.db collectionWithPath:@"MainBannersViewsCol"];
    self.bannersListener = [collection addSnapshotListener:^(FIRQuerySnapshot * _Nullable snapshot, NSError * _Nullable error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        
        if (error) {
            NSLog(@"[PPBannersManager] startListening error: %@", error);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, error);
            });
            return;
        }
        
        NSMutableArray<MainBannerModel *> *groups = [NSMutableArray array];
        for (FIRDocumentSnapshot *doc in snapshot.documents) {
            NSDictionary *data = doc.data;
            if (!data) continue;
            
            // Ensure the document ID is present in dictionary so model init can read it.
            NSMutableDictionary *dict = [NSMutableDictionary dictionaryWithDictionary:data];
            if (!dict[@"BannerViewID"]) {
                dict[@"BannerViewID"] = doc.documentID ?: @"";
            }
            if (!dict[@"docID"]) {
                dict[@"docID"] = doc.documentID ?: @"";
            }
            
            MainBannerModel *model = [[MainBannerModel alloc] initWithDictionary:dict];
            if (model) {
                [groups addObject:model];
            }
        }
        
        strongSelf.bannerGroups = [groups copy];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(strongSelf.bannerGroups, nil);
        });
    }];
}

- (void)stopListening {
    if (self.bannersListener) {
        [self.bannersListener remove];
        self.bannersListener = nil;
    }
}

- (void)addBannerGroup:(MainBannerModel *)bannerGroup completion:(void (^)(NSError * _Nullable))completion {
    if (!bannerGroup) {
        if (completion) completion([NSError errorWithDomain:@"PPBannersManager" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"bannerGroup is nil"}]);
        return;
    }
    
    // Use model -> dictionary (ensures consistent formatting)
    NSDictionary *data = [bannerGroup toDictionary];
    
    FIRCollectionReference *collection = [self.db collectionWithPath:@"MainBannersViewsCol"];
    
    if (bannerGroup.bannerViewID.length > 0) {
        // create or replace with merge to avoid erasing unrelated fields if doc exists
        FIRDocumentReference *docRef = [collection documentWithPath:bannerGroup.bannerViewID];
        [docRef setData:data merge:YES completion:^(NSError * _Nullable error) {
            if (error) {
                NSLog(@"Error adding/updating banner group with ID %@: %@", bannerGroup.bannerViewID, error);
            } else {
                NSLog(@"Banner group added/updated with ID: %@", bannerGroup.bannerViewID);
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(error);
            });
        }];
    } else {
        // No ID: add new document with auto-generated ID
        __block FIRDocumentReference *ref = [collection addDocumentWithData:data completion:^(NSError * _Nullable error) {
            if (error) {
                NSLog(@"Error adding banner group: %@", error);
            } else {
                NSLog(@"Banner group added with generated ID: %@", ref.documentID);
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(error);
            });
        }];
    }
}

- (void)updateBannerGroup:(MainBannerModel *)bannerGroup completion:(void (^)(NSError * _Nullable))completion {
    if (!bannerGroup || bannerGroup.bannerViewID.length == 0) {
        if (completion) completion([NSError errorWithDomain:@"PPBannersManager" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"Invalid bannerGroup or missing ID"}]);
        return;
    }
    
    NSDictionary *data = [bannerGroup toDictionary];
    
    FIRDocumentReference *docRef = [[self.db collectionWithPath:@"MainBannersViewsCol"] documentWithPath:bannerGroup.bannerViewID];
    
    // Use merge:YES so we don't remove fields that other parts of the app might be maintaining
    [docRef setData:data merge:YES completion:^(NSError * _Nullable error) {
        if (error) {
            NSLog(@"Error updating banner group %@: %@", bannerGroup.bannerViewID, error);
        } else {
            NSLog(@"Banner group %@ successfully updated", bannerGroup.bannerViewID);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(error);
        });
    }];
}


- (void)deleteBannerGroup:(MainBannerModel *)bannerGroup completion:(void (^)(NSError * _Nullable))completion {
    NSString *docID = bannerGroup.docID.length ? bannerGroup.docID : bannerGroup.bannerViewID;
    if (!docID.length || [docID containsString:@"/"]) { completion([self groupConflict]); return; }
    if (!bannerGroup || bannerGroup.bannerViewID.length == 0) {
        if (completion) completion([NSError errorWithDomain:@"PPBannersManager" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"Invalid bannerGroup or missing ID"}]);
        return;
    }
    
    FIRDocumentReference *docRef = [[self.db collectionWithPath:@"MainBannersViewsCol"] documentWithPath:docID];
    [docRef deleteDocumentWithCompletion:^(NSError * _Nullable error) {
        if (error) {
            NSLog(@"Error deleting banner group %@: %@", bannerGroup.bannerViewID, error);
        } else {
            NSLog(@"Banner group %@ deleted.", bannerGroup.bannerViewID);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(error);
        });
    }];
}



// Real-time listener that returns the registration and keeps self.bannerGroups in sync.
- (id<FIRListenerRegistration>)observeAllBanner:
(void (^)(NSArray<MainBannerModel *> * _Nullable items, NSError * _Nullable error))callback
{
    // ensure we don’t stack listeners
    [self stopListening];
    
    __weak typeof(self) weakSelf = self;
    self.bannersListener = [[self.db collectionWithPath:@"MainBannersViewsCol"]
                            addSnapshotListener:^(FIRQuerySnapshot * _Nullable snapshot, NSError * _Nullable error) {
        
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        
        if (error) {
            NSLog(@"[PPBannersManager] observeAllBanner error: %@", error);
            if (callback) callback(nil, error);
            return;
        }
        
        NSMutableArray<MainBannerModel *> *accum = [NSMutableArray array];
        for (FIRDocumentSnapshot *doc in snapshot.documents) {
            NSDictionary *data = doc.data;
            if (!data) continue;
            
            // Merge documentID so model always has it
            NSMutableDictionary *dict = [NSMutableDictionary dictionaryWithDictionary:data];
            dict[@"docID"] = doc.documentID;
            if (!dict[@"BannerViewID"]) {
                dict[@"BannerViewID"] = doc.documentID ?: @"";
            }
            
            MainBannerModel *model = [[MainBannerModel alloc] initWithDictionary:dict];
            if (model) [accum addObject:model];
        }
        
        strongSelf.bannerGroups = [accum copy];
        if (callback) callback(strongSelf.bannerGroups, nil);
    }];
    
    return self.bannersListener;
}

// Alias to match your VC code ([[PPBannersManager shared] observeAllMainBanners:…])
- (id<FIRListenerRegistration>)observeAllMainBanners:
(void (^)(NSArray<MainBannerModel *> * _Nullable items, NSError * _Nullable error))callback
{
    return [self observeAllBanner:callback];
}


#pragma mark - Child banners (subcollection)

- (void)addChildBanner:(PPBannerViewModel *)child
               toGroup:(NSString *)bannerViewID
            completion:(void (^)(NSError * _Nullable))completion {
    if (!bannerViewID || bannerViewID.length == 0 || !child) {
        if (completion) completion([NSError errorWithDomain:@"PPBannersManager"
                                                       code:-1
                                                   userInfo:@{NSLocalizedDescriptionKey: @"Invalid bannerViewID or child"}]);
        return;
    }
    
    NSDictionary *data = [child toDictionary];
    FIRCollectionReference *subCol = [[[self.db collectionWithPath:@"MainBannersViewsCol"]
                                       documentWithPath:bannerViewID]
                                      collectionWithPath:@"ChildBanners"];
    
    if (child.bannerID.length > 0) {
        FIRDocumentReference *doc = [subCol documentWithPath:child.bannerID];
        [doc setData:data merge:YES completion:^(NSError * _Nullable error) {
            if (completion) completion(error);
        }];
    } else {
        __block FIRDocumentReference *ref = [subCol addDocumentWithData:data completion:^(NSError * _Nullable error) {
            if (!error) {
                child.bannerID = ref.documentID;
            }
            if (completion) completion(error);
        }];
    }
}

- (id<FIRListenerRegistration>)observeChildBannersInGroup:(NSString *)bannerViewID
                                               completion:(void (^)(NSArray<PPBannerViewModel *> * _Nullable,
                                                                    NSError * _Nullable))completion {
    if (!bannerViewID.length) return nil;
    
    FIRCollectionReference *subCol = [[[self.db collectionWithPath:@"MainBannersViewsCol"]
                                       documentWithPath:bannerViewID]
                                      collectionWithPath:@"ChildBanners"];
    
    id<FIRListenerRegistration> listener = [subCol addSnapshotListener:^(FIRQuerySnapshot * _Nullable snapshot, NSError * _Nullable error) {
        if (error) {
            if (completion) completion(nil, error);
            return;
        }
        
        NSMutableArray *accum = [NSMutableArray array];
        for (FIRDocumentSnapshot *doc in snapshot.documents) {
            NSMutableDictionary *dict = [NSMutableDictionary dictionaryWithDictionary:doc.data];
            dict[@"BannerID"] = doc.documentID;
            PPBannerViewModel *child = [[PPBannerViewModel alloc] initWithDictionary:dict];
            if (child) [accum addObject:child];
        }
        if (completion) completion([accum copy], nil);
    }];
    
    return listener;
}


- (void)setVisibility:(BOOL)visible forGroup:(MainBannerModel *)group completion:(void (^)(NSError * _Nullable))completion {
    NSString *docID = group.docID.length ? group.docID : group.bannerViewID;
    if (!docID.length || [docID containsString:@"/"]) {
        completion([self groupConflict]);
        return;
    }
    FIRDocumentReference *ref = [[self.db collectionWithPath:@"MainBannersViewsCol"] documentWithPath:docID];
    [ref updateData:@{@"BannerViewVisible": @(visible)} completion:completion];
}

- (NSError *)groupConflict {
    return [NSError errorWithDomain:@"PPBannersManager" code:409
                            userInfo:@{NSLocalizedDescriptionKey: kLang(@"Banners_Group_Conflict")}];
}

- (void)saveGroup:(MainBannerModel *)group child:(PPBannerViewModel *)child
    creatingGroup:(BOOL)creatingGroup addingChild:(BOOL)addingChild includeSettings:(BOOL)includeSettings
       completion:(void (^)(NSError * _Nullable))completion {
    [self writeGroup:group child:child creating:creatingGroup adding:addingChild
            deleting:NO settings:includeSettings completion:completion];
}

// Only mutate the requested child in the latest snapshot. Filtered views are never a write source.
- (void)writeGroup:(MainBannerModel *)group child:(PPBannerViewModel *)child
          creating:(BOOL)creating adding:(BOOL)adding deleting:(BOOL)deleting settings:(BOOL)settings
        completion:(void (^)(NSError * _Nullable))completion {
    NSString *docID = group.docID.length ? group.docID : group.bannerViewID;
    NSError *conflict = [self groupConflict];
    if (!docID.length || [docID containsString:@"/"] || !group.bannerViewID.length ||
        [group.bannerViewID containsString:@"/"] || (child && !child.bannerID.length) ||
        (!child && (adding || deleting || !settings))) {
        completion(conflict);
        return;
    }
    FIRDocumentReference *ref = [[self.db collectionWithPath:@"MainBannersViewsCol"] documentWithPath:docID];
    NSDictionary *childFields = [child toDictionary];
    NSString *identifier = [child.bannerID copy];
    NSMutableDictionary *fields = settings ? [[group toDictionary] mutableCopy] : [NSMutableDictionary dictionary];
    [fields removeObjectForKey:@"ChildsPannersModels"];
    [self.db runTransactionWithBlock:^id(FIRTransaction *transaction, NSError **errorPointer) {
        FIRDocumentSnapshot *snapshot = [transaction getDocument:ref error:errorPointer];
        if (!snapshot) return nil;
        if (snapshot.exists == creating) {
            *errorPointer = conflict;
            return nil;
        }
        NSMutableDictionary *patch = [fields mutableCopy];
        if (childFields) {
            id raw = snapshot.data[@"ChildsPannersModels"];
            if (raw && ![raw isKindOfClass:NSArray.class]) {
                *errorPointer = conflict;
                return nil;
            }
            NSMutableArray *children = [raw mutableCopy] ?: [NSMutableArray array];
            NSUInteger match = NSNotFound;
            for (NSUInteger index = 0; index < children.count; index++) {
                NSDictionary *entry = children[index];
                if (![entry isKindOfClass:NSDictionary.class]) continue;
                if (![identifier isEqual:entry[@"ChildsPannerID"] ?: entry[@"ChildBannerID"]]) continue;
                if (match != NSNotFound || adding) {
                    *errorPointer = conflict;
                    return nil;
                }
                match = index;
            }
            if (adding) {
                [children addObject:childFields];
            } else if (match == NSNotFound) {
                *errorPointer = conflict;
                return nil;
            } else if (deleting) {
                [children removeObjectAtIndex:match];
            } else {
                NSMutableDictionary *entry = [children[match] mutableCopy];
                id taps = entry[@"pannerTapsCount"];
                [entry addEntriesFromDictionary:childFields];
                if (taps) entry[@"pannerTapsCount"] = taps;
                children[match] = entry;
            }
            patch[@"ChildsPannersModels"] = children;
        }
        if (creating) [transaction setData:patch forDocument:ref];
        else [transaction updateData:patch forDocument:ref];
        return @YES;
    } completion:^(id result, NSError *error) { completion(error); }];
}

- (void)addBanner:(PPBannerViewModel *)banner toGroup:(MainBannerModel *)group completion:(void (^)(NSError * _Nullable))completion {
    [self writeGroup:group child:banner creating:NO adding:YES deleting:NO settings:NO completion:completion];
}

- (void)deleteChildBanner:(PPBannerViewModel *)child inGroup:(MainBannerModel *)group completion:(void (^)(NSError * _Nullable))completion {
    [self writeGroup:group child:child creating:NO adding:NO deleting:YES settings:NO completion:completion];
}

- (void)updateChildBanner:(PPBannerViewModel *)child inGroup:(MainBannerModel *)group completion:(void (^)(NSError * _Nullable))completion {
    [self writeGroup:group child:child creating:NO adding:NO deleting:NO settings:NO completion:completion];
}

@end
