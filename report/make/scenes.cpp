// Writes the triangle lists of all the scenes in the report. The scenes come from board/cube.cpp, so they're
// exactly what the board draws.
//   ./scenes <folder>     one file per scene. For every picture: how many triangles, and then one per line.
#define main cube_main     // cube.cpp has a main of its own, and we only want the rest
#include "../../board/cube.cpp"
#undef main
#include <cstdio>
#include <functional>

using Scene = std::function<std::vector<Triangle>(int)>;

// One triangle as the GPU gets it: 168 bits, as 42 hex digits
std::string in_hex(const Triangle& t) {
    std::string bits, hex;
    auto add = [&](uint32_t value, int size) { for (int i = size - 1; i >= 0; i--) bits += value >> i & 1 ? '1' : '0'; };
    for (int16_t corner : {t.x0, t.y0, t.x1, t.y1, t.x2, t.y2}) add(uint32_t(corner), 10);
    for (int32_t depth : {t.z0, t.z_right, t.z_down}) add(uint32_t(depth), 32);
    add(t.colour, 12);
    for (size_t i = 0; i < bits.size(); i += 4) hex += "0123456789abcdef"[std::stoi(bits.substr(i, 4), nullptr, 2)];
    return hex;
}

void write_list(FILE* file, const std::vector<Triangle>& list) {
    std::fprintf(file, "%zu\n", list.size());
    for (const Triangle& t : list) std::fprintf(file, "%s\n", in_hex(t).c_str());
}

int main(int count, char** words) {
    if (count != 2) return std::puts("Usage: ./scenes <folder>"), 1;
    auto open = [&](const std::string& name) { return std::fopen((std::string(words[1]) + "/" + name + ".txt").c_str(), "w"); };

    // 12 pictures of a scene, spread over one full turn: first without the FPS text, then with it
    auto save = [&](const std::string& name, const Scene& scene, int turn) {
        for (bool text : {false, true}) {
            FILE* file = open(name + (text ? "_text" : "_plain"));
            for (int i = 0; i < 12; i++) {
                std::vector<Triangle> list = scene(i * turn / 12);
                // like on the board, there's no text when the list is too full for it
                if (text && list.size() + MOST_TEXT <= Gpu::MAX_TRIANGLES) add_text(list, "60 FPS  12.8 ms", 10, 8);
                write_list(file, list);
            }
            std::fclose(file);
        }
    };
    auto small = [&](int n) { save("small_" + std::to_string(n), [n](int p) { return n == 2 ? two_cubes(p) : ring_of_cubes(p, n); }, PICTURES); };
    auto big   = [&](int n) { save("big_"   + std::to_string(n), [n](int p) { return ball_of_cubes(p, n); }, PICTURES); };

    for (int n : {1, 2, 5, 10, 20, 30, 40, 50, 60, 70, 76, 85}) { small(n); big(n); }
    save("sphere", sphere_and_cube, 2 * PICTURES);
    for (int n : {11, 12, 13, 14, 15, 16}) big(n);      // from which one on is the sorter version faster?

    // One full round of the big cube in the sphere scene: every 6th of its 720 pictures, in six files
    for (int part = 0; part < 6; part++) {
        FILE* file = open("round_" + std::to_string(part));
        for (int i = 0; i < 20; i++) {
            std::vector<Triangle> list = sphere_and_cube((part * 20 + i) * 6);
            add_text(list, "60 FPS  12.8 ms", 10, 8);
            write_list(file, list);
        }
        std::fclose(file);
    }

    // One full turn of the two cubes, 360 pictures in four files. "make run TB=cube" draws the same ones.
    for (int part = 0; part < 4; part++) {
        FILE* file = open("turn_" + std::to_string(part));
        for (int i = 0; i < PICTURES / 4; i++) write_list(file, two_cubes(part * PICTURES / 4 + i));
        std::fclose(file);
    }
}
