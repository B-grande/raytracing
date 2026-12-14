#pragma once
#import <Metal/Metal.h>
#include <functional>
#include "scene.hpp"

// The callback supplies a finished, CPU-readable BGRA8Unorm surface.
using RenderFrame = std::function<id<MTLTexture>(bh::Scene, int, int)>;

// Call off the main thread. A nil result means the file was saved.
NSString *saveRender(NSURL *url, bool movie, bh::Scene scene, const RenderFrame &render);
