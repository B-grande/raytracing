#ifndef PERIAPSIS_CAMERA_HPP
#define PERIAPSIS_CAMERA_HPP
#ifndef __METAL_VERSION__
#include "scene.hpp"
#include "physics.hpp"
#endif

namespace bh {
#ifndef __METAL_VERSION__
using std::asin;
using std::atan2;
using std::exp2;
using std::fabs;
using std::floor;
using std::pow;
using std::tan;
#endif

struct RGB { float r, g, b; };

inline float gridLine(float angle) {
    float n = angle * (18.f/pi);
    return fabs(n - floor(n+0.5f)) < 0.008f ? 1.f : 0.f;
}

// Coordinates of the ray at infinity. The grid is a diagnostic, not a light source.
inline RGB skyGrid(Scene s, float phi, float tx, float ty) {
    float c = cos(s.elevation), t = sin(s.elevation);
    float y = t*cos(phi) + c*ty*sin(phi);
    float lon = s.azimuth + atan2(tx*sin(phi), c*cos(phi) - t*ty*sin(phi));
    float lat = asin(y < -1.f ? -1.f : (y > 1.f ? 1.f : y));
    float line = gridLine(lon) + gridLine(lat);
    return {line, line, line};
}

// Exact Euclidean comparison. The occluder is a unit sphere.
inline Hit straightRay(float alpha, float b, float node, bool disk) {
    if (disk && node < pi - alpha && (b >= 1.f || node + alpha < pi/2)) {
        float r = b / sin(alpha + node);
        if (r >= isco && r <= diskEdge) return {node, r};
    }
    return {pi - alpha, b < 1.f ? -1.f : 0.f};
}

// x and y are tangent-plane coordinates. The local ray direction is
// (-e_r + x e_right + y e_up) / sqrt(1 + x² + y²).
inline RGB radiance(Scene s, float x, float y) {
    float rho = sqrt(x*x + y*y);
    if (rho < 1.e-8f) return {0,0,0};
    float tx = (cos(s.roll)*x - sin(s.roll)*y) / rho;
    float ty = (sin(s.roll)*x + cos(s.roll)*y) / rho;
    float cosAlpha = 1.f / sqrt(1.f + rho*rho);
    float sinAlpha = rho * cosAlpha;
    float b = impactParameter(s.radius, sinAlpha);
    // Intersect the photon orbital plane with the disk plane every π radians.
    float node = atan2(-sin(s.elevation), cos(s.elevation)*ty);
    if (node <= 0.f) node += pi;
    Hit hit = s.bending ? propagate(s.radius, b, cosAlpha, node, s.mode != 1)
                        : straightRay(atan2(rho,1.f), s.radius*sinAlpha, node, s.mode != 1);
    if (hit.radius < 0.f) return {0,0,0};
    if (s.mode == 1) return skyGrid(s, hit.phi, tx, ty);
    if (hit.radius == 0.f) return {0,0,0};

    float flux = diskFlux(hit.radius, s.mass, s.accretion);
    float L = b * cos(s.elevation) * tx;
    float g = s.shifts && s.bending ? frequencyRatio(hit.radius, s.radius, L) : 1.f;
    if (s.mode == 2) {
        float reference = sigma*6500.f*6500.f*6500.f*6500.f/pi;
        float intensity = bolometricIntensity(flux, g) / reference;
        return {intensity, intensity, intensity};
    }
    float T = g * temperature(flux);
    return {relativePlanck(610.f,T), relativePlanck(550.f,T), relativePlanck(460.f,T)};
}

// Display only. Apply exposure and a common photographic response per band,
// followed by the standard sRGB transfer function. No texture or bloom pass.
inline float display(float radianceValue, float ev) {
    float x = radianceValue * exp2(ev);
    float c = x / (1.f + x);
    return c <= 0.0031308f ? 12.92f*c : 1.055f*pow(c,1.f/2.4f) - 0.055f;
}

inline RGB pixel(Scene s, int col, int row, int width, int height) {
    float scale = 2.f * tan(s.fov/2) / float(height);
    float x = (float(col) + 0.5f - float(width)/2) * scale;
    float y = (float(height)/2 - float(row) - 0.5f) * scale;
    // Integrate irradiance across the pixel footprint before display encoding.
    RGB sum = {0,0,0};
    int n = s.samples == 4 ? 4 : 1;
    if (n == 4 && s.bending) {
        // Higher-order images crowd around b_c = 3√3/2. Integrate finer there.
        float r2 = x*x + y*y;
        float b = impactParameter(s.radius, sqrt(r2/(1.f+r2)));
        if (fabs(b - 1.5f*sqrt(3.f)) < 0.04f + scale*s.radius) n = 16;
    }
    for (int i=0; i<n; ++i) {
        float dx = 0.f, dy = 0.f;
        if (n == 4) {
            dx = (float(i)-1.5f)*0.25f;
            dy = (i == 0 ? 0.125f : i == 1 ? -0.375f : i == 2 ? 0.375f : -0.125f);
        } else if (n == 16) {
            dx = (float(i%4)-1.5f)*0.25f;
            dy = (float(i/4)-1.5f)*0.25f;
        }
        RGB sampleValue = radiance(s, x+dx*scale, y+dy*scale);
        sum.r += sampleValue.r;
        sum.g += sampleValue.g;
        sum.b += sampleValue.b;
    }
    return {display(sum.r/n,s.exposure), display(sum.g/n,s.exposure), display(sum.b/n,s.exposure)};
}
} // namespace bh
#endif
