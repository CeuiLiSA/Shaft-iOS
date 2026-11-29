#import "ShaftImageEnhancer.h"
#include <ncnn/ncnn/net.h>
#include <algorithm>
#include <cmath>
#include <vector>

namespace {
int reflected(int position, int limit) {
    if (limit <= 1) return 0;
    int period = (limit - 1) * 2;
    int value = ((position % period) + period) % period;
    return value < limit ? value : period - value;
}

uint8_t byte(float value) {
    if (!std::isfinite(value)) return 0;
    return uint8_t(std::max(0.f, std::min(255.f, value + 0.5f)));
}

float sourceAlpha(const std::vector<uint8_t>& pixels, int width, int height, int x, int y) {
    float sx = std::max(0.f, std::min(float(width - 1), (x + 0.5f) / 2.f - 0.5f));
    float sy = std::max(0.f, std::min(float(height - 1), (y + 0.5f) / 2.f - 0.5f));
    int left = int(sx), top = int(sy);
    int right = std::min(left + 1, width - 1), bottom = std::min(top + 1, height - 1);
    float u = sx - left, v = sy - top;
    float a = pixels[(top * width + left) * 4 + 3] * (1 - u) + pixels[(top * width + right) * 4 + 3] * u;
    float b = pixels[(bottom * width + left) * 4 + 3] * (1 - u) + pixels[(bottom * width + right) * 4 + 3] * u;
    return a * (1 - v) + b * v;
}
}

@implementation ShaftImageEnhancer

+ (CGImageRef)enhanceImage:(CGImageRef)image parameters:(NSString *)parameters weights:(NSString *)weights
                    cugan:(BOOL)cugan progress:(BOOL (^)(double))progress {
    const int w = int(CGImageGetWidth(image)), h = int(CGImageGetHeight(image));
    if (w <= 0 || h <= 0 || size_t(w) * size_t(h) > 2'000'000 ||
        (cugan && size_t(w) * size_t(h) > 360'000)) return nullptr;
    const size_t inSize = size_t(w) * h * 4;
    std::vector<uint8_t> pixels(inSize);
    CGColorSpaceRef color = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    const auto bitmap = kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast;
    CGContextRef source = CGBitmapContextCreate(pixels.data(), w, h, 8, w * 4, color, bitmap);
    if (!source) {
        CGColorSpaceRelease(color);
        return nullptr;
    }
    CGContextDrawImage(source, CGRectMake(0, 0, w, h), image);
    CGContextRelease(source);
    CGColorSpaceRelease(color);

    ncnn::Net model;
    model.opt.num_threads = 3;
    model.opt.use_packing_layout = false;
    if (model.load_param(parameters.fileSystemRepresentation) != 0 ||
        model.load_model(weights.fileSystemRepresentation) != 0) return nullptr;
    const int outputWidth = w * 2, outputHeight = h * 2;
    std::vector<uint8_t> output(size_t(outputWidth) * outputHeight * 4);
    // Real-CUGAN's attention pools over the whole image. A single bounded
    // tensor preserves that context. ESRGAN is convolutional and uses overlap.
    const int tile = cugan ? std::max(w, h) : 128;
    const int pad = cugan ? 18 : 12;
    const int count = ((w + tile - 1) / tile) * ((h + tile - 1) / tile);
    int done = 0;
    for (int y = 0; y < h; y += tile) {
        for (int x = 0; x < w; x += tile) {
            if (!progress(double(done) / count)) return nullptr;
            const int tw = std::min(tile, w - x), th = std::min(tile, h - y);
            const int pw = tw + 2 * pad + (cugan ? tw % 2 : 0);
            const int ph = th + 2 * pad + (cugan ? th % 2 : 0);
            ncnn::Mat input(pw, ph, 3);
            if (input.empty()) return nullptr;
            for (int py = 0; py < ph; py++) {
                int iy = cugan ? reflected(y + py - pad, h) : std::max(0, std::min(h - 1, y + py - pad));
                for (int px = 0; px < pw; px++) {
                    int ix = cugan ? reflected(x + px - pad, w) : std::max(0, std::min(w - 1, x + px - pad));
                    const auto* rgba = &pixels[(iy * w + ix) * 4];
                    for (int c = 0; c < 3; c++) {
                        input.channel(c).row(py)[px] = rgba[3] > 0 ? float(rgba[c]) / rgba[3] : 0;
                    }
                }
            }
            auto extractor = model.create_extractor();
            ncnn::Mat enhanced;
            if (extractor.input(cugan ? "in0" : "data", input) != 0 ||
                extractor.extract(cugan ? "out0" : "output", enhanced) != 0 ||
                enhanced.c != 3 || enhanced.elempack != 1) return nullptr;
            const int inset = cugan ? 0 : 2 * pad;
            if (enhanced.w < tw * 2 + inset || enhanced.h < th * 2 + inset) return nullptr;
            for (int oy = 0; oy < th * 2; oy++) {
                for (int ox = 0; ox < tw * 2; ox++) {
                    const int row = y * 2 + oy, col = x * 2 + ox;
                    float alpha = sourceAlpha(pixels, w, h, col, row);
                    auto* rgba = &output[(row * outputWidth + col) * 4];
                    rgba[3] = byte(alpha);
                    for (int c = 0; c < 3; c++) {
                        const float predicted = enhanced.channel(c).row(oy + inset)[ox + inset];
                        rgba[c] = byte(std::max(0.f, std::min(1.f, predicted)) * alpha);
                    }
                }
            }
            done++;
        }
    }
    if (!progress(1)) return nullptr;

    CFDataRef data = CFDataCreate(nullptr, output.data(), CFIndex(output.size()));
    if (!data) return nullptr;
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
    CFRelease(data);
    if (!provider) return nullptr;
    color = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef result = CGImageCreate(outputWidth, outputHeight, 8, 32, outputWidth * 4,
                                    color, bitmap, provider, nullptr, true, kCGRenderingIntentDefault);
    CGColorSpaceRelease(color);
    CGDataProviderRelease(provider);
    return result;
}

@end
