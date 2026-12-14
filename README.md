# Periapsis

A C++20 ray tracer for a Schwarzschild black hole surrounded by a thin, optically thick disk. Each pixel follows a light ray back to the disk, the horizon, or empty sky. The CPU and Metal GPU run the same [equations](include/physics.hpp).

![Metal render from two degrees above the disk. Light from the far side forms the upper and lower arcs, and the approaching side appears brighter.](Assets/preview.png)

The image above is a render from the default camera. The narrow ring comes from rays that travel around the black hole before they reach the disk. The disk is steady and axisymmetric, so rotating the camera in azimuth alone leaves its appearance unchanged.

## Run on macOS

Use macOS 14 or later with a Metal GPU and Xcode or the Xcode Command Line Tools.

```sh
git clone https://github.com/B-grande/raytracing.git
cd raytracing
./build.sh
./Tests/check-orbits.sh
open Periapsis.app
```

Try **D** first. With the frequency shifts turned off, the two sides become equally bright. Press **B** to trace straight rays and watch the arcs disappear. Press **R** to restore the initial parameters.

| Control | Effect |
| --- | --- |
| Drag or use arrow keys | Change azimuth and elevation. Hold Shift for larger key steps. |
| Scroll or pinch | Move the observer radially |
| O or Space | Start or pause a camera sweep |
| B | Toggle Schwarzschild propagation and a flat-space comparison |
| D | Toggle gravitational and Doppler shifts in curved spacetime |
| G | Trace the sky coordinate grid without the disk |
| T | Switch between the three thermal bands and bolometric intensity |
| [ and ] | Halve or double the accretion rate |
| Comma and period | Halve or double the mass |
| Minus and plus | Adjust exposure in half stops |
| F | Switch between one ray per pixel and adaptive sampling |
| R or double-click | Restore the starting view and physical parameters |
| H | Hide or show keyboard hints |
| P and M | Save a 4K PNG or a 10-second 1080p H.264 camera sweep |

## Run with just C++

The reference renderer uses the C++ standard library and writes binary PPM images. It works without Metal or the macOS front end. Angles on the command line are in degrees.

```sh
./build.sh --cpu-only
.build/render --width 1920 > disk.ppm
.build/render --elevation 12 --mass 1e9 --accretion 0.0005 > inclined.ppm
.build/render --bolometric --no-shift > symmetric.ppm
.build/render --grid > grid.ppm
```

## Read the equations

Start with [the model and units](PHYSICS.md). The main calculations fit in two headers.

| File | What to look for |
| --- | --- |
| [physics.hpp](include/physics.hpp) | Geodesic integration, disk crossings, Page–Thorne flux, frequency shifts, and Planck radiation |
| [camera.hpp](include/camera.hpp) | Camera projection, radiance, sampling, and conversion to display values |
| [scene.hpp](include/scene.hpp) | Starting physical parameters and viewing geometry |
| [render.cpp](src/render.cpp) | Portable C++ command-line renderer |
| [orbits.cpp](Tests/orbits.cpp) | Independent numerical checks and symmetry tests |
| [platform](platform) | Thin Metal dispatch kernel and Objective-C++ adapters for the macOS window, GPU, and exports |

The model assumes zero spin, circular gas orbits, and a steady disk. Its temperature profile sets the light output. There is no noise texture, hand-painted glow, or fluid animation. A camera sweep changes the observer position while the gas distribution stays fixed.
