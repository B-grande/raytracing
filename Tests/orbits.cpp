#include "camera.hpp"

#include <cmath>
#include <cstdio>
#include <initializer_list>
#include <numbers>

namespace {
using std::numbers::pi;
int checks = 0, failures = 0;

void check(const char* name, double actual, double expected, double tolerance = 0) {
    ++checks;
    if (!std::isfinite(actual) || !std::isfinite(expected) ||
        std::abs(actual - expected) > tolerance) {
        std::fprintf(stderr, "%s: got %.12g, expected %.12g +/- %.3g\n",
                     name, actual, expected, tolerance);
        ++failures;
    }
}

void relative(const char* name, double actual, double expected, double tolerance) {
    check(name, actual, expected, std::abs(expected) * tolerance);
}

void testOrbits() {
    // The photon sphere is a fixed point. Hermite interpolation exactly
    // reproduces u(t) = 1 + 2t² + t³ for t = phi / 2 and endpoint slopes du/dphi.
    const auto circular = bh::stepRK4({2.f/3.f, 0.f}, 0.098f);
    check("photon sphere u", circular.u, 2./3., 1e-7);
    check("photon sphere slope", circular.v, 0., 1e-7);
    check("Hermite cubic", bh::interpolateU({1,0}, {4,3.5f}, 2.f, .25f), 1.140625);

    // Static observer at R = 20. The inward cosine follows from the null invariant.
    auto ray = [](float b, float node = -1.f) {
        return bh::propagate(20.f, b, std::sqrt(1.f - b*b*.95f/400.f), node, node >= 0);
    };
    check("radial", ray(0).radius, -1);
    check("near radial", ray(.01f).radius, -1);
    check("inside critical impact", ray(2.598f).radius, -1);

    // Reference angles from double-precision integration with 0.0001 radian steps.
    auto escapes = [&](float b, double phi, double tolerance) {
        const auto hit = ray(b);
        check("escape flag", hit.radius, 0);
        check("escape angle", hit.phi, phi, tolerance);
    };
    escapes(2.6f, 9.82160959244, .002);
    escapes(3.f, 4.71043425901, .00005);
    escapes(5.f, 3.47941217767, .00005);
    escapes(10.f, 2.85515896454, .00005);

    // Disk crossings from a separate order-15 Taylor expansion of u'' = 1.5u² - u.
    check("unobstructed capture", ray(2.f).radius, -1);
    check("foreground gas before capture", ray(2.f,.25f).radius, 5.81444122749, .00005);
    check("inside inner edge", ray(2.f,.75f).radius, -1);
    float inward = std::sqrt(1.f - .25f * (1.f-1.f/60.f));
    check("outside outer edge", bh::propagate(60.f, 30.f, inward, .01f, true).radius, 0);
    const auto second = ray(3.f,1.15f);
    check("second node", second.phi, 1.15 + pi, 1e-6);
    check("second image", second.radius, 7.35384380220, .0005);
    const auto third = ray(2.61f,1.02f);
    check("third node", third.phi, 1.02 + 2*pi, 1e-6);
    check("third image", third.radius, 3.96699318280, .002);

    // Propagate across periapsis and bound the largest error, not only the last.
    const float b = bh::impactParameter(20.f, .25f);
    relative("local angle to impact", b, 5. / std::sqrt(.95), 2e-7);
    bh::Orbit y{.05f, std::sqrt(1.f - .25f*.25f) / b};
    double maxError = 0;
    for (int i = 0; i < 45; ++i) {
        y = bh::stepRK4(y, .075f);
        const double u = y.u, v = y.v;
        const double error = std::abs((v*v + u*u*(1 - u)) * b*b - 1);
        if (!std::isfinite(error) || error > maxError) maxError = error;
    }
    check("outgoing after turning point", y.v < 0, true);
    check("null energy invariant", maxError, 0, 2e-6);
}

// Independent Page–Thorne quadrature in R = r c² / (GM). For circular
// Schwarzschild orbits (E - Omega L) dL/dR = (R - 6) / [2 sqrt(R) (R - 3)].
double referenceFlux(double r, double mass, double rate) {
    constexpr double c = 299792458., G = 6.67430e-11, sun = 1.98847e30, year = 31557600.;
    const double R = 2*r, length = G * mass * sun / (c*c);
    constexpr int n = 2048;
    const double h = (R - 6) / n;
    double integral = 0;
    for (int i = 0; i <= n; ++i) {
        const double s = 6 + i*h;
        const int weight = (i == 0 || i == n) ? 1 : (i%2 ? 4 : 2);
        integral += weight * (s - 6) / (2 * std::sqrt(s) * (s - 3));
    }
    integral *= h/3;
    const double power = rate * sun / year * c*c;
    const double minusOmegaPrime = 1.5 / std::pow(R, 2.5);
    return power / (4*pi * length*length * R) * minusOmegaPrime * integral / (1 - 3/R);
}

void testDisk() {
    constexpr float mass = 1e9f, rate = .002f;
    check("inside ISCO", bh::diskFlux(2.f, mass, rate), 0);
    check("zero torque at ISCO", bh::diskFlux(3.f, mass, rate), 0);
    check("beyond disk", bh::diskFlux(bh::diskEdge+0.1f, mass, rate), 0);
    const float x0 = std::sqrt(6.f), x = x0 + .0005f;
    check("quadratic ISCO limit", bh::torqueIntegral(x) / ((x - x0)*(x - x0)),
          std::sqrt(6.) / 3., .0005);
    for (float r : {3.01f, 3.06f, 4.f, 6.f, 14.f, bh::diskEdge}) {
        // Near the ISCO a float rounding error in sqrt(2r) affects the small difference.
        relative("Page-Thorne flux", bh::diskFlux(r, mass, rate),
                 referenceFlux(r, mass, rate), r < 3.1f ? 5e-4 : 5e-6);
    }
    relative("mass and accretion scaling", bh::diskFlux(6.f, 2*mass, 3*rate),
             .75 * referenceFlux(6, mass, rate), 5e-6);
}

void testRadiation() {
    // Independent local-frame calculation: gravitational shift times Doppler
    // factor. The photon travels opposite the direction of the backward ray.
    constexpr double r = 6., observer = 20.;
    const double beta = 1 / std::sqrt(2 * (r - 1));
    const double gravity = std::sqrt((1 - 1/r) / (1 - 1/observer));
    for (float L : {-4.f, 0.f, 4.f}) {
        const double mu = -L * std::sqrt(1 - 1/r) / r;
        const double g = gravity * std::sqrt(1 - beta*beta) / (1 - beta*mu);
        relative("orbital and gravitational frequency shift",
                 bh::frequencyRatio(r, observer, L), g, 3e-7);
    }

    constexpr double h = 6.62607015e-34, c = 299792458., k = 1.380649e-23;
    const double sigma = 2 * std::pow(pi,5) * std::pow(k,4) / (15 * std::pow(h,3) * c*c);
    const double flux = sigma * std::pow(6500., 4);
    relative("Stefan-Boltzmann temperature", bh::temperature(flux), 6500, 2e-7);
    relative("bolometric redshift", bh::bolometricIntensity(flux, .75f),
             sigma * std::pow(.75 * 6500, 4) / pi, 3e-7);
    check("cold blackbody", bh::relativePlanck(550, 0), 0);
    check("Planck normalization", bh::relativePlanck(550, 6500), 1);
    for (double nm : {430., 550., 680.}) {
        const double theta = h*c / (nm * 1e-9 * k);
        for (double T : {3500., 12000.}) {
            relative("Planck radiance ratio", bh::relativePlanck(nm, T),
                     std::expm1(theta/6500.) / std::expm1(theta/T), 2e-6);
        }
    }
}

void testObserver() {
    auto s = bh::defaults();
    check("radial ray in shadow", bh::radiance(s,0,0).r, 0);
    auto left = bh::radiance(s,-.04f,.06f), right = bh::radiance(s,.04f,.06f);
    check("approaching side brighter", left.r > right.r && right.r > 0, true);
    s.azimuth = 1.1f;
    check("axial symmetry", bh::radiance(s,-.04f,.06f).r, left.r);
    s.elevation *= -1;
    relative("equatorial reflection", bh::radiance(s,-.04f,-.06f).r, left.r, 1e-4);
    s.elevation *= -1;
    s.shifts = 0;
    relative("symmetry with shifts off", bh::radiance(s,-.04f,.06f).r,
             bh::radiance(s,.04f,.06f).r, 1e-5);
    s.bending = 0;
    check("far arc disappears in flat space", bh::radiance(s,-.04f,.06f).r, 0);
    check("foreground remains in flat space", bh::radiance(s,.04f,-.005f).r > 0, true);
    s = bh::defaults();
    s.mode = 2;
    auto intensity = bh::radiance(s,-.04f,.06f);
    check("bolometric output", intensity.r == intensity.g && intensity.g == intensity.b
          && intensity.r > 0, true);
}
} // namespace

int main() {
    testOrbits();
    testDisk();
    testRadiation();
    testObserver();
    std::printf("Physics checks passed: %d/%d\n", checks - failures, checks);
    return failures ? 1 : 0;
}
