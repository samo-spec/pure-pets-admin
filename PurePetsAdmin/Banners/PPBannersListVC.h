//
//  PPBannersListVC.h
//  PurePetsAdmin
//
//  Flagship Beyond-FAANG Apple-grade Banners Command Center
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface PPBannersListVC : UIViewController

/// Provided only by Campaign Studio when both group and draft access are available.
@property (nonatomic, copy, nullable) void (^onHomeDraftRequested)(NSString *groupID, NSString *bannerID);

- (void)reloadBannersData;

@end

NS_ASSUME_NONNULL_END
