// Portable reference renderer. Write a binary PPM file to standard output.
#include "camera.hpp"
#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <string_view>
#include <thread>
#include <vector>

int main(int argc, char** argv) {
    bh::Scene s = bh::defaults();
    int width = 1280;
    for (int i=1; i<argc; ++i) {
        std::string_view option(argv[i]);
        if (option == "--grid") s.mode = 1;
        else if (option == "--bolometric") s.mode = 2;
        else if (option == "--flat") s.bending = 0;
        else if (option == "--no-shift") s.shifts = 0;
        else if (option == "--fast") s.samples = 1;
        else {
            auto usage = [] {
                std::fprintf(stderr,
                    "Usage: render [--width 1280] [--elevation 2] [--radius 60] [--fov 14]\n"
                    "  [--mass 1e9] [--accretion 0.0005] [--exposure 3] [--fast] [--flat]\n"
                    "  [--no-shift] [--bolometric | --grid] > image.ppm\n");
                return 2;
            };
            if (++i == argc) return usage();
            char* end = nullptr;
            float v = std::strtof(argv[i], &end);
            if (*end || end == argv[i] || !std::isfinite(v)) return usage();
            if (option == "--width" && v >= 16 && v <= 8192 && v == std::floor(v)) width = int(v);
            else if (option == "--elevation" && std::abs(v) <= 90 && v != 0) s.elevation = v*bh::pi/180;
            else if (option == "--radius" && v >= 15 && v <= 500) s.radius = v;
            else if (option == "--fov" && v > 0 && v < 180) s.fov = v*bh::pi/180;
            else if (option == "--mass" && v >= 1 && v <= 1.e12f) s.mass = v;
            else if (option == "--accretion" && v > 0 && v <= 1.e3f) s.accretion = v;
            else if (option == "--exposure" && std::abs(v) <= 40) s.exposure = v;
            else return usage();
        }
    }
    int height = width * 9 / 16;
    std::vector<unsigned char> image(width*height*3);
    std::atomic<int> nextRow{0};
    auto render = [&] {
        for (int y = nextRow++; y < height; y = nextRow++) {
            for (int x=0; x<width; ++x) {
                auto rgb = bh::pixel(s, x, y, width, height);
                int offset = 3*(y*width+x);
                for (float c : {rgb.r, rgb.g, rgb.b})
                    image[offset++] = static_cast<unsigned char>(255*std::clamp(c,0.f,1.f) + 0.5f);
            }
        }
    };
    std::vector<std::thread> workers;
    for (unsigned i=1; i<std::thread::hardware_concurrency(); ++i) workers.emplace_back(render);
    render();
    for (auto& t : workers) t.join();
    std::printf("P6\n%d %d\n255\n",width,height);
    return std::fwrite(image.data(),1,image.size(),stdout) == image.size() ? 0 : 1;
}
