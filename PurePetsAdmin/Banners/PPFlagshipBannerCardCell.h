//
//  PPFlagshipBannerCardCell.h
//  PurePetsAdmin
//

#import <UIKit/UIKit.h>
#import "MainBannerModel.h"
#import "PPBannerViewModel.h"

NS_ASSUME_NONNULL_BEGIN

@class PPFlagshipBannerCardCell;

@protocol PPFlagshipBannerCardDelegate <NSObject>
@optional
- (void)bannerCardCell:(PPFlagshipBannerCardCell *)cell didTapPreviewForBanner:(PPBannerViewModel *)banner inGroup:(MainBannerModel *)group;
- (void)bannerCardCell:(PPFlagshipBannerCardCell *)cell didTapEditForBanner:(PPBannerViewModel *)banner inGroup:(MainBannerModel *)group;
- (void)bannerCardCell:(PPFlagshipBannerCardCell *)cell didToggleActive:(BOOL)active forBanner:(PPBannerViewModel *)banner inGroup:(MainBannerModel *)group;
- (void)bannerCardCell:(PPFlagshipBannerCardCell *)cell didTapMoreOptionsForBanner:(PPBannerViewModel *)banner inGroup:(MainBannerModel *)group sourceView:(UIView *)sourceView;
- (void)bannerCardCell:(PPFlagshipBannerCardCell *)cell didSelectBanner:(PPBannerViewModel *)banner;
- (void)bannerCardCell:(PPFlagshipBannerCardCell *)cell didChangeArtworkFailure:(BOOL)failed;
- (void)bannerCardCell:(PPFlagshipBannerCardCell *)cell showGroupMenuFrom:(UIView *)sourceView;
- (void)bannerCardCellDidRequestAdd:(PPFlagshipBannerCardCell *)cell;
@end

@interface PPFlagshipBannerCardCell : UITableViewCell

@property (nonatomic, strong, readonly, nullable) MainBannerModel *groupModel;
@property (nonatomic, strong, readonly, nullable) PPBannerViewModel *bannerModel;
@property (nonatomic, weak, nullable) id<PPFlagshipBannerCardDelegate> delegate;

+ (NSString *)reuseIdentifier;
+ (nullable NSString *)reviewReasonForBanner:(PPBannerViewModel *)banner;
+ (NSString *)displayTitleForBanner:(PPBannerViewModel *)banner;

- (void)configureWithBanner:(PPBannerViewModel *)banner
                      group:(MainBannerModel *)group
                  indexPath:(NSIndexPath *)indexPath;

/// The strip may be filtered. The group always contains every child.
- (void)configureWithGroup:(MainBannerModel *)group
            visibleBanners:(NSArray<PPBannerViewModel *> *)banners
                  selected:(nullable PPBannerViewModel *)selected
                 placement:(NSString *)placement
                  subtitle:(NSString *)subtitle
                 canManage:(BOOL)canManage;
- (void)selectBanner:(PPBannerViewModel *)banner;

@end

NS_ASSUME_NONNULL_END
