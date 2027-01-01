/*
 * runtime/BitmapCompat.m
 *
 * Implements the narrow NSColorSpace / NSBitmapImageRep surface Factorio uses
 * for PNG decoding on macOS, backed by iOS ImageIO + CoreGraphics (unpremultiplied
 * sRGB RGBA8).
 */
#import <Accelerate/Accelerate.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>

@interface NSColorSpace : NSObject
+ (instancetype)sRGBColorSpace;
+ (instancetype)genericRGBColorSpace;
+ (instancetype)deviceRGBColorSpace;
@end

@implementation NSColorSpace
+ (instancetype)sRGBColorSpace {
    static NSColorSpace *space;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ space = [NSColorSpace new]; });
    return space;
}
+ (instancetype)genericRGBColorSpace { return [self sRGBColorSpace]; }
+ (instancetype)deviceRGBColorSpace { return [self sRGBColorSpace]; }
@end

@interface NSBitmapImageRep : NSObject
@property(nonatomic, strong) NSMutableData *pixels;
@property(nonatomic) NSInteger width;
@property(nonatomic) NSInteger height;
@end

@implementation NSBitmapImageRep
+ (instancetype)imageRepWithData:(NSData *)data {
    if (!data) return nil;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) return nil;
    CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    CFRelease(source);
    if (!image) return nil;

    size_t width = CGImageGetWidth(image);
    size_t height = CGImageGetHeight(image);
    if (!width || !height || width > SIZE_MAX / 4 / height) {
        CGImageRelease(image);
        return nil;
    }

    NSBitmapImageRep *rep = [self new];
    rep.width = (NSInteger)width;
    rep.height = (NSInteger)height;
    rep.pixels = [NSMutableData dataWithLength:width * height * 4];

    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    vImage_CGImageFormat fmt = {
        .bitsPerComponent = 8,
        .bitsPerPixel = 32,
        .colorSpace = srgb,
        .bitmapInfo = (CGBitmapInfo)(kCGImageAlphaLast | kCGBitmapByteOrderDefault),
        .version = 0,
        .decode = NULL,
        .renderingIntent = kCGRenderingIntentDefault,
    };
    vImage_Buffer buf = {
        .data = rep.pixels.mutableBytes,
        .height = (vImagePixelCount)height,
        .width = (vImagePixelCount)width,
        .rowBytes = width * 4,
    };
    vImage_Error verr = vImageBuffer_InitWithCGImage(&buf, &fmt, NULL, image, kvImageNoAllocate);
    if (verr == kvImageNoError) {
        CGColorSpaceRelease(srgb);
        CGImageRelease(image);
        return rep;
    }

    // Fallback: CoreGraphics premultiplied draw + straight-alpha unpremultiply.
    CGContextRef ctx = CGBitmapContextCreate(
        rep.pixels.mutableBytes,
        width,
        height,
        8,
        width * 4,
        srgb,
        (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big)
    );
    CGColorSpaceRelease(srgb);
    if (!ctx) {
        CGImageRelease(image);
        return nil;
    }

    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)width, (CGFloat)height), image);
    CGContextRelease(ctx);
    CGImageRelease(image);

    // Undo premultiplication because Factorio expects straight RGBA8.
    uint8_t *p = rep.pixels.mutableBytes;
    const size_t count = width * height;
    for (size_t i = 0; i < count; i++, p += 4) {
        unsigned a = p[3];
        if (a > 0 && a < 255) {
            p[0] = (uint8_t)MIN(255u, (p[0] * 255u + a / 2u) / a);
            p[1] = (uint8_t)MIN(255u, (p[1] * 255u + a / 2u) / a);
            p[2] = (uint8_t)MIN(255u, (p[2] * 255u + a / 2u) / a);
        }
    }
    return rep;
}

- (unsigned char *)bitmapData { return self.pixels.mutableBytes; }
- (NSInteger)pixelsWide { return self.width; }
- (NSInteger)pixelsHigh { return self.height; }
- (NSInteger)bitsPerPixel { return 32; }
- (NSInteger)samplesPerPixel { return 4; }
- (NSColorSpace *)colorSpace { return [NSColorSpace sRGBColorSpace]; }
- (instancetype)bitmapImageRepByRetaggingWithColorSpace:(NSColorSpace *)space { (void)space; return self; }
- (instancetype)bitmapImageRepByConvertingToColorSpace:(NSColorSpace *)space renderingIntent:(NSInteger)intent {
    (void)space; (void)intent;
    return self;
}
@end
