#ifndef PERIAPSIS_PHYSICS_HPP
#define PERIAPSIS_PHYSICS_HPP

// The exact same scalar functions run in C++ tests and the Metal kernel.
#ifdef __METAL_VERSION__
#include <metal_stdlib>
#define BH_CONST constant
#else
#include <cmath>
#define BH_CONST inline constexpr
#endif

namespace bh {
#ifdef __METAL_VERSION__
using namespace metal;
#else
using std::sqrt;
using std::log;
using std::exp;
using std::sin;
using std::cos;
#endif

BH_CONST float pi = 3.141592653589793f;
BH_CONST float isco = 3.f;                  // r_s = 2GM/c²
BH_CONST float diskEdge = 24.f;
BH_CONST float sigma = 5.670374419e-8f;     // W m⁻² K⁻⁴

// Null geodesic in its orbital plane. u = r_s / r, v = du / dφ.
// v² + u²(1 - u) = 1/b², with b measured in r_s.
struct Orbit { float u, v; };
struct Hit {
    float phi;
    float radius; // >0 disk, 0 infinity, -1 horizon, -2 integration limit
};

inline float impactParameter(float observer, float sinAlpha) {
    return observer * sinAlpha / sqrt(1.f - 1.f / observer);
}

inline float acceleration(float u) { return 1.5f * u * u - u; }

inline Orbit stepRK4(Orbit y, float h) {
    float v1 = y.v, a1 = acceleration(y.u);
    float v2 = y.v + h*a1/2, a2 = acceleration(y.u + h*v1/2);
    float v3 = y.v + h*a2/2, a3 = acceleration(y.u + h*v2/2);
    float v4 = y.v + h*a3,   a4 = acceleration(y.u + h*v3);
    return {y.u + (h/6)*(v1 + 2*v2 + 2*v3 + v4),
            y.v + (h/6)*(a1 + 2*a2 + 2*a3 + a4)};
}

// Cubic Hermite interpolation locates crossings between integration steps.
inline float interpolateU(Orbit a, Orbit b, float h, float t) {
    float d = b.u - a.u;
    return a.u + t*(h*a.v + t*(3*d - h*(2*a.v+b.v) + t*(h*(a.v+b.v)-2*d)));
}

inline Hit propagate(float observer, float b, float cosAlpha, float node, bool disk) {
    if (b < 1.e-6f) return {0.f, -1.f};
    Orbit y = {1.f / observer, cosAlpha / b};
    float phi = 0.f;
    float h = b * 0.24f < 0.075f ? b * 0.24f : 0.075f;
    for (int i = 0; i < 256; ++i) {
        Orbit prev = y;
        y = stepRK4(prev, h);
        // The opaque disk can intercept a ray even on a capture trajectory.
        if (disk && phi + h >= node) {
            float u = interpolateU(prev, y, h, (node - phi) / h);
            if (u >= 1.f/diskEdge && u <= 1.f/isco) return {node, 1.f/u};
            node += pi;
        }
        if (y.u >= 1.f) return {phi+h, -1.f};
        if (y.u <= 0.f) {
            float t = prev.u / (prev.u - y.u);
            t += interpolateU(prev, y, h, t) / (prev.u - y.u);
            return {phi + h*t, 0.f};
        }
        phi += h;
    }
    return {phi, -2.f};
}

// Page–Thorne zero-torque flux per face. x = sqrt(r c² / GM).
// Integral from sqrt(6) to x of (s² - 6)/(s² - 3) ds.
// Near the ISCO use its Taylor series to avoid subtracting nearly equal terms.
inline float torqueIntegral(float x) {
    float a = sqrt(3.f), x0 = sqrt(6.f), dx = x - x0;
    if (dx <= 0.f) return 0.f;
    if (dx < 0.02f)
        return dx*dx * (x0/3.f - (7.f/9.f)*dx + (x0/3.f)*dx*dx);
    return dx - (a/2) * log(((x-a)*(x0+a)) / ((x+a)*(x0-a)));
}

inline float diskFlux(float r, float solarMasses, float solarMassesPerYear) {
    if (r <= isco || r > diskEdge) return 0.f;
    float x = sqrt(2*r);
    // 3c⁶ / (8π G² M_sun year), evaluated in SI before converting to float.
    const float scale = 3.100067535e32f;
    float normalization = scale * solarMassesPerYear / (solarMasses * solarMasses);
    return normalization * torqueIntegral(x) / ((2*r - 3) * (2*r) * (2*r) * x);
}

inline float temperature(float flux) { return sqrt(sqrt(flux / sigma)); }

// Backward tracing flips the sign of the photon's axial angular momentum.
// L is for the backward ray. The gas follows a prograde circular orbit.
inline float frequencyRatio(float r, float observer, float L) {
    float omega = sqrt(0.5f / (r*r*r));
    return sqrt((1.f - 1.5f/r) / (1.f - 1.f/observer)) / (1.f + omega*L);
}

inline float bolometricIntensity(float flux, float g) {
    return (flux/pi) * (g*g) * (g*g);
}

// Planck radiance at fixed wavelength, divided by B_lambda(6500 K).
// Invariance of I_nu / nu³ gives B_nu(g T) for a shifted blackbody.
inline float relativePlanck(float wavelengthNm, float observedK) {
    if (observedK <= 0.f) return 0.f;
    float theta = 1.438776877e7f / wavelengthNm; // hc / (k_B lambda) in kelvin
    if (theta > 80.f * observedK) return 0.f;
    return (exp(theta / 6500.f) - 1.f) / (exp(theta / observedK) - 1.f);
}
} // namespace bh
#undef BH_CONST
#endif
