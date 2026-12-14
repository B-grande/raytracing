// macOS presentation and Metal dispatch. All ray math lives in the shared C++ headers.
#import <AppKit/AppKit.h>
#import <MetalKit/MetalKit.h>
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <algorithm>
#include <cmath>
#include <numbers>
#include "scene.hpp"
#include "export.hpp"

namespace {
constexpr float degree = std::numbers::pi_v<float> / 180;

struct Metal {
    id<MTLDevice> device = nil;
    id<MTLCommandQueue> queue = nil;
    id<MTLComputePipelineState> tracer = nil;

    NSString *start() {
        queue = [device newCommandQueue];
        if (!queue) return @"No Metal device available. Open the app on a Mac desktop.";
        NSError *error = nil;
        NSURL *url = [NSBundle.mainBundle URLForResource:@"tracer" withExtension:@"metal"];
        if (!url) return @"Missing tracer.metal";
        NSString *source = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:&error];
        if (!source) return error.localizedDescription;
        auto lib = [device newLibraryWithSource:source options:nil error:&error];
        if (!lib) return error.localizedDescription;
        auto trace = [lib newFunctionWithName:@"trace"];
        auto check = [lib newFunctionWithName:@"checkRays"];
        if (!trace || !check) return @"Missing Metal kernel";
        tracer = [device newComputePipelineStateWithFunction:trace error:&error];
        if (!tracer) return error.localizedDescription;
        auto test = [device newComputePipelineStateWithFunction:check error:&error];
        if (!test) return error.localizedDescription;

        auto rays = [device newBufferWithLength:6*sizeof(simd_float2) options:MTLResourceStorageModeShared];
        auto cmd = [queue commandBuffer];
        auto enc = [cmd computeCommandEncoder];
        if (!rays || !enc) return @"Cannot allocate GPU test buffers";
        [enc setComputePipelineState:test];
        [enc setBuffer:rays offset:0 atIndex:0];
        [enc dispatchThreads:MTLSizeMake(6,1,1) threadsPerThreadgroup:MTLSizeMake(6,1,1)];
        [enc endEncoding];
        [cmd commit];
        [cmd waitUntilCompleted];
        if (cmd.error) return cmd.error.localizedDescription;
        const auto *ray = static_cast<const simd_float2 *>(rays.contents);
        constexpr float expected[] = {-1, 9.82161f, 4.710434f, 3.479412f, 2.855159f, -1};
        for (int i = 0; i < 6; ++i) {
            bool pass = expected[i] < 0 ? ray[i].y == -1.f
                : ray[i].y == 0 && std::abs(ray[i].x - expected[i]) < (i == 1 ? 0.012f : 0.00025f);
            if (!pass) return [NSString stringWithFormat:@"Metal ray %d failed (φ=%g, r=%g)",
                                                        i+1, ray[i].x, ray[i].y];
        }
        return nil;
    }

    id<MTLCommandBuffer> encode(bh::Scene scene, id<MTLTexture> target) const {
        auto cmd = [queue commandBuffer];
        auto enc = [cmd computeCommandEncoder];
        if (!enc || !target) return nil;
        [enc setComputePipelineState:tracer];
        [enc setBytes:&scene length:sizeof(scene) atIndex:0];
        [enc setTexture:target atIndex:0];
        [enc dispatchThreads:MTLSizeMake(target.width, target.height, 1)
          threadsPerThreadgroup:MTLSizeMake(8,8,1)];
        [enc endEncoding];
        return cmd;
    }

    // Each export gets one reusable texture, independent of the window's drawables.
    RenderFrame offscreen() const {
        return [gpu = *this, texture = (id<MTLTexture>)nil](bh::Scene scene, int w, int h) mutable
                -> id<MTLTexture> {
            if (!texture || texture.width != NSUInteger(w) || texture.height != NSUInteger(h)) {
                auto d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                width:w height:h mipmapped:NO];
                d.usage = MTLTextureUsageShaderWrite;
                d.storageMode = MTLStorageModeShared;
                texture = [gpu.device newTextureWithDescriptor:d];
            }
            auto cmd = gpu.encode(scene, texture);
            [cmd commit];
            [cmd waitUntilCompleted];
            return cmd.status == MTLCommandBufferStatusCompleted ? texture : nil;
        };
    }
};

void alert(NSString *message) {
    NSAlert *box = [NSAlert new];
    box.messageText = @"Periapsis";
    box.informativeText = message;
    [box runModal];
}

void smokeTest(Metal gpu, NSString *error) {
    NSURL *folder = NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent;
    auto log = [folder URLByAppendingPathComponent:@"smoke-status.txt"];
    auto png = [folder URLByAppendingPathComponent:@"smoke.png"];
    auto mp4 = [folder URLByAppendingPathComponent:@"smoke.mp4"];
    if ([png checkResourceIsReachableAndReturnError:nil] || [mp4 checkResourceIsReachableAndReturnError:nil])
        error = @"Remove existing smoke.png and smoke.mp4 before testing.";
    if (!error) error = saveRender(png, false, bh::defaults(), gpu.offscreen());
    if (!error) error = saveRender(mp4, true, bh::defaults(), gpu.offscreen());
    NSString *result = error ?: [gpu.device.name stringByAppendingString:@" · 6/6 ray checks · PNG and MP4 passed"];
    [result writeToURL:log atomically:YES encoding:NSUTF8StringEncoding error:nil];
    dispatch_async(dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
}
} // namespace

@interface Viewer : MTKView <NSWindowDelegate> {
    Metal gpu;
    bh::Scene scene;
    NSTextField *hints;
    bool orbit, exporting;
    float startElevation, startAzimuth;
    double phase, lastFrame, lastTitle;
}
- (void)start;
@end

@implementation Viewer
- (void)start {
    self.paused = YES;
    self.framebufferOnly = NO;
    self.colorspace = NSColorSpace.sRGBColorSpace.CGColorSpace;
    self.colorPixelFormat = MTLPixelFormatBGRA8Unorm;
    hints = [NSTextField labelWithString:
        @"Drag to rotate    Scroll to zoom    O orbit    B lensing    D shifts    G grid    T flux    "
         "± EV    [ ] accretion    , . mass    F samples    R reset    P PNG    M MP4    H hide"];
    hints.font = [NSFont systemFontOfSize:11];
    hints.textColor = [NSColor colorWithWhite:0.85 alpha:1];
    hints.alignment = NSTextAlignmentCenter;
    hints.frame = NSMakeRect(0, 10, self.bounds.size.width, 18);
    hints.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
    [self addSubview:hints];
    scene = bh::defaults();
    gpu.device = self.device;
    NSString *error = gpu.start();
    bool smoke = [NSProcessInfo.processInfo.arguments containsObject:@"--smoke-test"];
#ifdef PERIAPSIS_SMOKE_TEST
    smoke = true;
#endif
    if (smoke) {
        Metal renderer = gpu;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            @autoreleasepool { smokeTest(renderer, error); }
        });
    } else if (error) {
        alert(error);
        [NSApp terminate:nil];
    }
    if (!error) [self refresh];
}

- (BOOL)acceptsFirstResponder { return YES; }
- (void)windowWillClose:(NSNotification *)note { [NSApp terminate:nil]; }

- (void)updateTitle {
    NSString *view = scene.mode == 1 ? @"Grid" : (scene.mode == 2 ? @"Bolometric" : @"Thermal");
    self.window.title = [NSString stringWithFormat:
        @"Periapsis   ·   %@   ·   %.1f Rₛ   ·   %+.1f°   ·   %+.1f EV   ·   %d spp%@%@%@",
        view, scene.radius, scene.elevation / degree, scene.exposure, scene.samples,
        scene.bending ? @"" : @"   ·   Straight rays", scene.shifts ? @"" : @"   ·   No shift",
        exporting ? @"   ·   Exporting…" : @""];
    self.window.subtitle = [NSString stringWithFormat:@"M = %.3g M☉     Ṁ = %.3g M☉/yr     %@",
                                scene.mass, scene.accretion, self.device.name];
}

- (void)refresh {
    self.enableSetNeedsDisplay = !orbit;
    self.paused = !orbit;
    [self updateTitle];
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)rect {
    if (!gpu.tracer || self.window.miniaturized) return;
    auto drawable = self.currentDrawable;
    if (!drawable) return;
    if (orbit) {
        double now = CACurrentMediaTime();
        phase += std::min(now-lastFrame, 0.1) * 10 * degree;
        lastFrame = now;
        // A sweep in elevation makes the motion visible even for an axisymmetric disk.
        float amplitude = std::min(24*degree, 89*degree - std::abs(startElevation));
        scene.elevation = startElevation + std::copysign(amplitude, startElevation) * std::pow(std::sin(phase), 2);
        scene.azimuth = startAzimuth + phase;
        if (now - lastTitle > 0.2) { [self updateTitle]; lastTitle = now; }
    }
    auto cmd = gpu.encode(scene, drawable.texture);
    [cmd presentDrawable:drawable];
    [cmd commit];
}

- (void)move:(float)yaw tilt:(float)pitch {
    orbit = false;
    phase = 0;
    scene.azimuth += yaw;
    scene.elevation = std::clamp(scene.elevation + pitch, -89*degree, 89*degree);
    if (std::abs(scene.elevation) < 0.0001f)
        scene.elevation = std::copysign(0.0001f, pitch);
    [self refresh];
}
- (void)mouseDown:(NSEvent *)e {
    [self.window makeFirstResponder:self];
    if (e.clickCount == 2) { scene = bh::defaults(); orbit = false; phase = 0; [self refresh]; }
}
- (void)mouseDragged:(NSEvent *)e {
    float scale = 135 * degree / self.bounds.size.height;
    [self move:-e.deltaX * scale tilt:e.deltaY * scale];
}
- (void)zoom:(float)step {
    scene.radius = std::clamp(scene.radius * std::exp(step), 15.f, 80.f);
    [self refresh];
}
- (void)scrollWheel:(NSEvent *)e { [self zoom:-e.scrollingDeltaY*(e.hasPreciseScrollingDeltas ? 0.002 : 0.055)]; }
- (void)magnifyWithEvent:(NSEvent *)e { [self zoom:-e.magnification]; }
- (void)rotateWithEvent:(NSEvent *)e { scene.roll += e.rotation * degree; [self refresh]; }

- (void)exportMovie:(BOOL)movie {
    if (exporting) return;
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.allowedContentTypes = @[movie ? UTTypeMPEG4Movie : UTTypePNG];
    panel.nameFieldStringValue = movie ? @"Periapsis-Orbit.mp4" : @"Periapsis.png";
    if ([panel runModal] != NSModalResponseOK) return;
    NSURL *url = panel.URL;
    exporting = true;
    [self updateTitle];
    bh::Scene snapshot = scene;
    snapshot.samples = 4;
    auto render = gpu.offscreen();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSString *error = saveRender(url, movie, snapshot, render);
            dispatch_async(dispatch_get_main_queue(), ^{
                self->exporting = false;
                [self updateTitle];
                if (error) alert(error);
            });
        }
    });
}
- (void)saveImage:(id)sender { [self exportMovie:NO]; }
- (void)saveMovie:(id)sender { [self exportMovie:YES]; }

- (void)keyDown:(NSEvent *)e {
    NSString *key = e.charactersIgnoringModifiers.lowercaseString;
    float step = (e.modifierFlags & NSEventModifierFlagShift ? 5 : 1) * degree;
    if (!key.length) return;
    switch ([key characterAtIndex:0]) {
        case NSLeftArrowFunctionKey:  [self move:-step tilt:0]; return;
        case NSRightArrowFunctionKey: [self move:step tilt:0]; return;
        case NSUpArrowFunctionKey:    [self move:0 tilt:step]; return;
        case NSDownArrowFunctionKey:  [self move:0 tilt:-step]; return;
        case 'o': case ' ':
            if (e.isARepeat) return;
            if (!orbit && phase == 0) { startAzimuth = scene.azimuth; startElevation = scene.elevation; }
            orbit = !orbit;
            lastFrame = CACurrentMediaTime();
            break;
        case 'b': scene.bending = !scene.bending; break;
        case 'd': scene.shifts = !scene.shifts; break;
        case 'g': scene.mode = scene.mode == 1 ? 0 : 1; break;
        case 't': scene.mode = scene.mode == 2 ? 0 : 2; break;
        case 'f': scene.samples = scene.samples == 4 ? 1 : 4; break;
        case '+': case '=': scene.exposure = std::min(16.f, scene.exposure + 0.5f); break;
        case '-': scene.exposure = std::max(-16.f, scene.exposure - 0.5f); break;
        case '[': scene.accretion = std::max(1e-6f, scene.accretion * 0.5f); break;
        case ']': scene.accretion = std::min(1.f, scene.accretion * 2.f); break;
        case ',': scene.mass = std::max(1e6f, scene.mass * 0.5f); break;
        case '.': scene.mass = std::min(1e10f, scene.mass * 2.f); break;
        case 'r': scene = bh::defaults(); orbit = false; phase = 0; break;
        case 'h': hints.hidden = !hints.hidden; break;
        case 27: hints.hidden = NO; break;
        case 'p': [self exportMovie:NO]; return;
        case 'm': [self exportMovie:YES]; return;
        default: [super keyDown:e]; return;
    }
    [self refresh];
}
@end

int main() {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        NSMenu *menu = [NSMenu new];
        NSMenu *appMenu = [NSMenu new];
        [menu addItemWithTitle:@"Periapsis" action:NULL keyEquivalent:@""].submenu = appMenu;
        [appMenu addItemWithTitle:@"Quit Periapsis" action:@selector(terminate:) keyEquivalent:@"q"];
        NSMenu *file = [[NSMenu alloc] initWithTitle:@"File"];
        [menu addItemWithTitle:@"File" action:NULL keyEquivalent:@""].submenu = file;
        [file addItemWithTitle:@"Export 4K PNG…" action:@selector(saveImage:) keyEquivalent:@"e"];
        [file addItemWithTitle:@"Export Orbit Movie…" action:@selector(saveMovie:) keyEquivalent:@"E"];
        [file addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];
        app.mainMenu = menu;
        auto style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                     NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable;
        NSRect frame = NSMakeRect(0,0,1180,690);
        __attribute__((objc_precise_lifetime)) NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:style
                                                   backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        window.contentMinSize = NSMakeSize(760,420);
        Viewer *view = [[Viewer alloc] initWithFrame:frame device:MTLCreateSystemDefaultDevice()];
        window.contentView = view;
        window.delegate = view;
        [window center];
        [view start];
        [window makeFirstResponder:view];
        [window makeKeyAndOrderFront:nil];
        [app run];
    }
}
