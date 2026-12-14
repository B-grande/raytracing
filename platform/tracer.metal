// The build script prepends scene.hpp, physics.hpp and camera.hpp.
// This file only adapts Metal threads and textures to the shared C++ code.
using namespace metal;

kernel void trace(texture2d<float, access::write> output [[texture(0)]],
                  constant bh::Scene &scene [[buffer(0)]],
                  uint2 tid [[thread_position_in_grid]]) {
    int width = output.get_width(), height = output.get_height();
    if (tid.x >= uint(width) || tid.y >= uint(height)) return;
    bh::RGB p = bh::pixel(scene, tid.x, tid.y, width, height);
    output.write(float4(p.r, p.g, p.b, 1.f), tid);
}

kernel void checkRays(device float2* out [[buffer(0)]], uint i [[thread_position_in_grid]]) {
    const float impact[6] = {2.598f, 2.6f, 3.f, 5.f, 10.f, 0.01f};
    if (i >= 6) return;
    float b = impact[i];
    bh::Hit h = bh::propagate(20.f, b, sqrt(1.f-b*b*0.95f/400.f), 0.f, false);
    out[i] = float2(h.phi, h.radius);
}
