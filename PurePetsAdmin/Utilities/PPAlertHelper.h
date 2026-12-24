
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, PPAlertType) {
    PPAlertTypeSuccess,
    PPAlertTypeError,
    PPAlertTypeWarning,
    PPAlertTypeInfo,
    PPAlertTypeConfirmation,
    PPAlertTypeTextInput
};

typedef NS_ENUM(NSInteger, PPAlertActionStyle) {
    PPAlertActionStylePrimary = 0,
    PPAlertActionStyleSecondary,
    PPAlertActionStyleDestructive,
    PPAlertActionStyleCancel
};

typedef void (^AlertCompletionBlock)(NSString * _Nullable text, BOOL didConfirm);
typedef void (^PPAlertSimpleActionBlock)(void);

@interface PPAlert : UIView

@property (nonatomic, assign) BOOL autoFocusTextField;

/// UIKit-compatible adapter; construct directly on the main thread.
/// PPAlertHelper conveniences also accept background-thread callers.
- (instancetype)initWithType:(PPAlertType)type
                      title:(NSString *)title
                   subtitle:(NSString * _Nullable)subtitle
                       icon:(UIImage * _Nullable)icon
                confirmTitle:(NSString * _Nullable)confirmTitle
                 cancelTitle:(NSString * _Nullable)cancelTitle
               confirmAction:(AlertCompletionBlock _Nullable)confirmAction
                cancelAction:(void(^ _Nullable)(void))cancelAction;

/// Presentation is serialized per app window. Action callbacks run on main
/// after dismissal; nil resolves the focused foreground app window.
- (void)showInViewController:(UIViewController * _Nullable)vc;

@end

@interface PPAlertHelper : NSObject

+ (void)showSuccessIn:(UIViewController * _Nullable)vc
                title:(NSString *)title
             subtitle:(NSString * _Nullable)subtitle
             OKAction:(AlertCompletionBlock _Nullable)okAction
    NS_SWIFT_NAME(showSuccess(in:title:subtitle:okAction:));

+ (void)showFailIn:(UIViewController * _Nullable)vc
             title:(NSString *)title
          subtitle:(NSString * _Nullable)subtitle
        completion:(void (^ _Nullable)(void))completion;

+ (void)showConfirmationIn:(UIViewController * _Nullable)vc
                     title:(NSString *)title
                  subtitle:(NSString * _Nullable)subtitle
             confirmButton:(NSString * _Nullable)confirmTitle
              cancelButton:(NSString * _Nullable)cancelTitle
                      icon:(UIImage * _Nullable)icon
               confirmBlock:(AlertCompletionBlock _Nullable)confirmBlock
                cancelBlock:(void(^ _Nullable)(void))cancelBlock
    NS_SWIFT_NAME(showConfirmation(in:title:subtitle:confirmButton:cancelButton:icon:confirmBlock:cancelBlock:));

+ (void)showDestructiveConfirmationIn:(UIViewController * _Nullable)vc
                                title:(NSString *)title
                             subtitle:(NSString * _Nullable)subtitle
                        confirmButton:(NSString * _Nullable)confirmTitle
                         cancelButton:(NSString * _Nullable)cancelTitle
                                 icon:(UIImage * _Nullable)icon
                         confirmBlock:(AlertCompletionBlock _Nullable)confirmBlock
                          cancelBlock:(void(^ _Nullable)(void))cancelBlock
    NS_SWIFT_NAME(showDestructiveConfirmation(in:title:subtitle:confirmButton:cancelButton:icon:confirmBlock:cancelBlock:));

+ (void)showThreeActionConfirmationIn:(UIViewController * _Nullable)vc
                                title:(NSString *)title
                             subtitle:(NSString * _Nullable)subtitle
                        primaryButton:(NSString * _Nullable)primaryTitle
                         primaryStyle:(UIAlertActionStyle)primaryStyle
                      secondaryButton:(NSString * _Nullable)secondaryTitle
                       secondaryStyle:(UIAlertActionStyle)secondaryStyle
                       tertiaryButton:(NSString * _Nullable)tertiaryTitle
                        tertiaryStyle:(UIAlertActionStyle)tertiaryStyle
                         primaryBlock:(PPAlertSimpleActionBlock _Nullable)primaryBlock
                       secondaryBlock:(PPAlertSimpleActionBlock _Nullable)secondaryBlock
                        tertiaryBlock:(PPAlertSimpleActionBlock _Nullable)tertiaryBlock;

/// Presents a bottom sheet action list matching the consumer iOS action sheet.
/// Returns the tapped action index, or -1 if cancelled.
+ (void)showActionSheetIn:(UIViewController * _Nullable)vc
                    title:(NSString *)title
                 subtitle:(NSString * _Nullable)subtitle
                  actions:(NSArray<NSString *> *)actions
             actionStyles:(NSArray<NSNumber *> * _Nullable)actionStyles
              cancelTitle:(NSString * _Nullable)cancelTitle
               completion:(void (^ _Nullable)(NSInteger index))completion;

/// Presents a scrollable choice list through the same window-scoped PPAlert
/// queue. Cancellation does not select an option; indexes match the input list.
+ (void)showOptionsIn:(UIViewController * _Nullable)vc
                title:(NSString *)title
             subtitle:(NSString * _Nullable)subtitle
              options:(NSArray<NSString *> *)options
          cancelTitle:(NSString *)cancelTitle
            selection:(void (^)(NSUInteger index))selection;

/// Presents a 6-digit OTP verification code sheet matching the consumer iOS app.
+ (void)showVerificationCodeIn:(UIViewController * _Nullable)vc
                         title:(NSString *)title
                      subtitle:(NSString * _Nullable)subtitle
                   placeholder:(NSString *)placeholder
                       confirm:(NSString *)confirm
                        cancel:(NSString *)cancel
                    completion:(void (^)(NSString * _Nullable code))completion;

+ (void)showTextFieldAlertIn:(UIViewController * _Nullable)vc
                       title:(NSString *)title
                    subtitle:(NSString * _Nullable)subtitle
                 placeholder:(NSString * _Nullable)placeholder
                 initialText:(NSString * _Nullable)initialText
                 confirmText:(NSString * _Nullable)confirmText
                  cancelText:(NSString * _Nullable)cancelText
                  completion:(AlertCompletionBlock)completion
    NS_SWIFT_NAME(showTextField(in:title:subtitle:placeholder:initialText:confirmText:cancelText:completion:));

+ (void)showTextFieldAlertIn:(UIViewController * _Nullable)vc
                       title:(NSString *)title
                    subtitle:(NSString * _Nullable)subtitle
                 placeholder:(NSString * _Nullable)placeholder
                 initialText:(NSString * _Nullable)initialText
                 confirmText:(NSString * _Nullable)confirmText
                  cancelText:(NSString * _Nullable)cancelText
                 destructive:(BOOL)destructive
                  completion:(AlertCompletionBlock)completion
    NS_SWIFT_NAME(showTextField(in:title:subtitle:placeholder:initialText:confirmText:cancelText:destructive:completion:));

+ (void)showDestructiveTextFieldAlertIn:(UIViewController * _Nullable)vc
                                  title:(NSString *)title
                               subtitle:(NSString * _Nullable)subtitle
                            placeholder:(NSString * _Nullable)placeholder
                            initialText:(NSString * _Nullable)initialText
                            confirmText:(NSString * _Nullable)confirmText
                             cancelText:(NSString * _Nullable)cancelText
                                   icon:(UIImage * _Nullable)icon
                             completion:(AlertCompletionBlock)completion
    NS_SWIFT_NAME(showDestructiveTextField(in:title:subtitle:placeholder:initialText:confirmText:cancelText:icon:completion:));

+ (void)showSuccessIn:(UIViewController * _Nullable)vc title:(NSString *)title subtitle:(NSString * _Nullable)subtitle;
+ (void)showErrorIn:(UIViewController * _Nullable)vc title:(NSString *)title subtitle:(NSString * _Nullable)subtitle;
+ (void)showErrorIn:(UIViewController * _Nullable)vc
              title:(NSString *)title
           subtitle:(NSString * _Nullable)subtitle
         completion:(void (^ _Nullable)(void))completion;
+ (void)showWarningIn:(UIViewController * _Nullable)vc title:(NSString *)title subtitle:(NSString * _Nullable)subtitle;
+ (void)showInfoIn:(UIViewController * _Nullable)vc title:(NSString *)title subtitle:(NSString * _Nullable)subtitle
    NS_SWIFT_NAME(showInfo(in:title:subtitle:));
+ (void)showInfoIn:(UIViewController * _Nullable)vc
             title:(NSString *)title
          subtitle:(NSString * _Nullable)subtitle
     primaryButton:(NSString *)primaryButton
   secondaryButton:(NSString *)secondaryButton
      primaryBlock:(PPAlertSimpleActionBlock _Nullable)primaryBlock
    secondaryBlock:(PPAlertSimpleActionBlock _Nullable)secondaryBlock;
+ (void)showSuccessIn:(UIViewController * _Nullable)vc
                title:(NSString *)title
             subtitle:(NSString * _Nullable)subtitle
        confirmAction:(AlertCompletionBlock _Nullable)confirmAction
         cancelAction:(void (^ _Nullable)(void))cancelAction;
+ (void)showWarningIn:(UIViewController * _Nullable)vc
                title:(NSString *)title
             subtitle:(NSString * _Nullable)subtitle
           completion:(void (^ _Nullable)(void))completion;
+ (void)showInfoIn:(UIViewController * _Nullable)vc
             title:(NSString *)title
          subtitle:(NSString * _Nullable)subtitle
        completion:(void (^ _Nullable)(void))completion;

#pragma mark - Auto-typed convenience

/// Convenience that auto-routes to success / error / warning / info based on
/// the title string. Falls back to ``showErrorIn:title:subtitle:`` when the
/// type cannot be inferred.
+ (void)showAlertIn:(UIViewController * _Nullable)vc
              title:(NSString *)title
           subtitle:(NSString * _Nullable)subtitle;

#pragma mark - Backward-compatible (old PPAlertHelper API)

+ (void)showConfirmationIn:(UIViewController * _Nullable)vc
                     title:(NSString *)title
                  subtitle:(NSString * _Nullable)subtitle
               placeholder:(NSString * _Nullable)placeholder
             confirmButton:(NSString * _Nullable)confirmTitle
              cancelButton:(NSString * _Nullable)cancelTitle
              confirmBlock:(void(^_Nullable)(void))confirmBlock
               cancelBlock:(void(^_Nullable)(void))cancelBlock;

+ (void)showConfirmationIn:(UIViewController * _Nullable)vc
                     title:(NSString *)title
                  subtitle:(NSString * _Nullable)subtitle
               placeholder:(NSString * _Nullable)placeholder
             confirmButton:(NSString * _Nullable)confirmTitle
              cancelButton:(NSString * _Nullable)cancelTitle
                      icon:(UIImage * _Nullable)icon
              confirmBlock:(void(^_Nullable)(void))confirmBlock
               cancelBlock:(void(^_Nullable)(void))cancelBlock;

+ (void)showTextPromptIn:(UIViewController * _Nullable)vc
                   title:(NSString *)title
                subtitle:(NSString * _Nullable)subtitle
             placeholder:(NSString * _Nullable)placeholder
             initialText:(NSString * _Nullable)initialText
             confirmText:(NSString * _Nullable)confirmText
              cancelText:(NSString * _Nullable)cancelText
              completion:(void(^)(NSString * _Nullable text))completion;

+ (void)showTextPromptIn:(UIViewController * _Nullable)vc
                   title:(NSString *)title
                subtitle:(NSString * _Nullable)subtitle
             placeholder:(NSString * _Nullable)placeholder
             initialText:(NSString * _Nullable)initialText
             confirmText:(NSString * _Nullable)confirmText
              cancelText:(NSString * _Nullable)cancelText
             secureEntry:(BOOL)secureEntry
            keyboardType:(UIKeyboardType)keyboardType
              completion:(void(^)(NSString * _Nullable text))completion;

@end

NS_ASSUME_NONNULL_END
