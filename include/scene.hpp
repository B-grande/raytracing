#ifndef PERIAPSIS_SCENE_HPP
#define PERIAPSIS_SCENE_HPP

namespace bh {
// Same scalar layout on the CPU and GPU. Distances in Schwarzschild radii,
// angles in radians, mass in solar masses, accretion in solar masses/year.
struct Scene {
    float radius, elevation, azimuth, roll;
    float fov, exposure, mass, accretion;
    int mode, bending, shifts, samples;
};

inline Scene defaults() {
    const float degree = 0.01745329252f;
    return {60.f, 2*degree, 0.f, 0.f, 14*degree, 3.f, 1.e9f, 5.e-4f,
            0, 1, 1, 4};
}
} // namespace bh
#endif
