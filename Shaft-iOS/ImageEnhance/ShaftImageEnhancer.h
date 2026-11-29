#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

@interface ShaftImageEnhancer : NSObject
+ (nullable CGImageRef)enhanceImage:(CGImageRef)image
                        parameters:(NSString *)parameters
                           weights:(NSString *)weights
                             cugan:(BOOL)cugan
                          progress:(BOOL (^)(double))progress CF_RETURNS_RETAINED NS_SWIFT_NAME(enhanceImage(_:parameters:weights:cugan:progress:));
@end

NS_ASSUME_NONNULL_END
