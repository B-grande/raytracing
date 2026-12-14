#include "export.hpp"
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <numbers>

namespace {
bool readPixels(id<MTLTexture> frame, void *data, size_t stride, size_t w, size_t h) {
    if (!data || stride < 4*w || frame.width != w || frame.height != h ||
        frame.pixelFormat != MTLPixelFormatBGRA8Unorm) return false;
    [frame getBytes:data bytesPerRow:stride fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    return true;
}

NSString *writePNG(NSURL *url, bh::Scene scene, const RenderFrame &render) {
    constexpr int w = 3840, h = 2160;
    auto frame = render(scene, w, h);
    if (!frame) return @"Could not render the image.";
    auto rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto bitmap = CGBitmapContextCreate(nullptr, w, h, 8, 4*w, rgb,
        kCGBitmapByteOrder32Little | CGBitmapInfo(kCGImageAlphaNoneSkipFirst));
    CGColorSpaceRelease(rgb);
    if (!bitmap) return @"Could not allocate the image.";
    bool copied = readPixels(frame, CGBitmapContextGetData(bitmap), 4*w, w, h);
    auto image = copied ? CGBitmapContextCreateImage(bitmap) : nullptr;
    CGContextRelease(bitmap);
    if (!image) return @"Could not read the image from Metal.";
    auto dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.png"), 1, nullptr);
    if (dest) CGImageDestinationAddImage(dest, image, nullptr);
    CGImageRelease(image);
    bool ok = dest && CGImageDestinationFinalize(dest);
    if (dest) CFRelease(dest);
    return ok ? nil : @"Could not write the PNG.";
}

// A prescribed camera path, independent of GPU or encoder throughput.
bh::Scene cameraAt(bh::Scene scene, float fraction) {
    constexpr float pi = std::numbers::pi_v<float>, deg = pi / 180;
    float phase = pi * fraction;
    float room = std::max(0.f, 88*deg - std::abs(scene.elevation));
    float rise = std::copysign(std::min(24*deg, 0.75f*room), scene.elevation);
    scene.azimuth += 40*deg * (1 - std::cos(phase));
    scene.elevation += rise * std::sin(phase) * std::sin(phase);
    return scene;
}

NSString *writeMovie(NSURL *url, bh::Scene scene, const RenderFrame &render) {
    constexpr int w = 1920, h = 1080, fps = 30, count = 10*fps;
    NSError *error = nil;
    auto writer = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeMPEG4 error:&error];
    if (!writer) return error.localizedDescription ?: @"Could not create the movie.";
    NSDictionary *settings = @{
        AVVideoCodecKey: AVVideoCodecTypeH264, AVVideoWidthKey: @(w), AVVideoHeightKey: @(h),
        AVVideoCompressionPropertiesKey: @{AVVideoAverageBitRateKey: @20000000,
            AVVideoExpectedSourceFrameRateKey: @(fps), AVVideoAllowFrameReorderingKey: @NO,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel, AVVideoMaxKeyFrameIntervalKey: @(fps)},
        AVVideoColorPropertiesKey: @{AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2}
    };
    auto input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
    input.expectsMediaDataInRealTime = NO;
    auto buffers = [AVAssetWriterInputPixelBufferAdaptor
        assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:nil];
    if (![writer canAddInput:input]) return @"H.264 encoding is unavailable.";
    [writer addInput:input];
    if (![writer startWriting]) return writer.error.localizedDescription ?: @"Could not start encoding.";
    [writer startSessionAtSourceTime:kCMTimeZero];
    auto fail = [&](NSString *message) {
        NSString *reason = writer.error.localizedDescription ?: message;
        if (writer.status == AVAssetWriterStatusWriting) [writer cancelWriting];
        return reason;
    };

    for (int i = 0; i < count; ++i) @autoreleasepool {
        auto frame = render(cameraAt(scene, float(i)/(count-1)), w, h);
        if (!frame) return fail(@"Could not render a movie frame.");
        auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(30);
        while (!input.readyForMoreMediaData) {
            if (writer.status != AVAssetWriterStatusWriting || std::chrono::steady_clock::now() >= deadline)
                return fail(@"The encoder stopped accepting frames.");
            [NSThread sleepForTimeInterval:0.002];
        }
        CVPixelBufferRef buffer = nullptr;
        // Allocate a CPU-writable BGRA buffer directly. The encoder may not
        // expose a usable pool for every GPU and hardware codec combination.
        CVReturn result = CVPixelBufferCreate(nullptr, w, h, kCVPixelFormatType_32BGRA, nullptr, &buffer);
        if (result != kCVReturnSuccess)
            return fail([NSString stringWithFormat:@"Could not allocate video frame %d (CoreVideo %d).",i,result]);
        bool ok = CVPixelBufferLockBaseAddress(buffer, 0) == kCVReturnSuccess;
        if (ok) {
            ok = readPixels(frame, CVPixelBufferGetBaseAddress(buffer), CVPixelBufferGetBytesPerRow(buffer), w, h);
            CVPixelBufferUnlockBaseAddress(buffer, 0);
        }
        ok = ok && [buffers appendPixelBuffer:buffer withPresentationTime:CMTimeMake(i, fps)];
        CVPixelBufferRelease(buffer);
        if (!ok) return fail(@"Could not encode a video frame.");
    }
    [input markAsFinished];
    [writer endSessionAtSourceTime:CMTimeMake(count, fps)];
    auto done = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 60*NSEC_PER_SEC)) ||
        writer.status != AVAssetWriterStatusCompleted) return fail(@"Could not finalize the movie.");
    return nil;
}
} // namespace

NSString *saveRender(NSURL *url, bool movie, bh::Scene scene, const RenderFrame &render) {
    // Stage next to the destination so an incomplete export never replaces a good file.
    NSString *name = [NSString stringWithFormat:@".%@.%@", NSUUID.UUID.UUIDString, movie ? @"mp4" : @"png"];
    NSURL *temp = [url.URLByDeletingLastPathComponent URLByAppendingPathComponent:name];
    scene.samples = 4;
    NSString *error = movie ? writeMovie(temp, scene, render) : writePNG(temp, scene, render);
    if (!error && std::rename(temp.fileSystemRepresentation, url.fileSystemRepresentation) == 0) return nil;
    [NSFileManager.defaultManager removeItemAtURL:temp error:nil];
    return error ?: @"Could not save the finished file at this location.";
}
