// Spins cubes and a sphere on the monitor.
//
//   sudo ./cube             load the FPGA and spin two cubes, until you press Ctrl+C
//   sudo ./cube 10          ten cubes in a ring. Any number from 1 to 85 works.
//   sudo ./cube 40 --big    40 cubes that are as big as in the ring of 10, so there's a lot to draw
//   sudo ./cube sphere      a sphere, and a big cube behind it that goes over the edge of the screen
//   sudo ./cube 10 --fast   ten again, but don't wait for the monitor: how fast can the GPU go?
//   sudo ./cube 10 --gpu gpu   the same on another GPU: gpu, tile_gpu or tile_gpu2 (that's the normal one).
//                           gpu_dram and tile_gpu2_dram are the ones with their pictures in the DRAM.
//   sudo ./cube 1080p       only show the 1080p test picture, to see if the monitor accepts it
//   ./cube --print 3        only print what the CPU would write for the first 3 pictures
//
// The text at the top of the screen says how many pictures you see every second (FPS), and how many
// milliseconds the GPU needs to draw one. It's made of triangles too.
//
// This is the CPU's part of the job. For every picture it turns the cubes a little, works out
// where the corners land on the screen, and sends the triangles to the GPU.
// With two cubes it's the same maths as scripts/make_cube.py, so the pictures are the same as in
// the simulation.
#include <algorithm>
#include <array>
#include <cctype>
#include <chrono>
#include <cmath>
#include <csignal>
#include <iostream>
#include <map>

#include "gpu.hpp"

// The GPU's picture
const int WIDTH = 320, HEIGHT = 240;

// The scene
const int    PICTURES = 360;        // one full turn, so 6 seconds at 60 pictures a second
const double SIZE     = 1.4;        // how wide each of the two cubes is
const double DISTANCE = 4.0;        // from the camera to the middle of the scene
const double ZOOM     = 230;        // makes everything bigger on the screen
const double NEAR = 2.0, FAR = 6.0; // the distances that get the smallest and the largest depth
const double VERY_FAR = 16.0;       // instead of FAR, for the scene with the big cube in the background

using Point   = std::array<double, 3>;    // x points right, y up and z towards the camera
using Cube    = std::array<Point, 8>;     // its eight corners
using Face    = std::array<Point, 3>;     // one triangle of the sphere
using Colour  = std::array<int, 3>;       // red, green and blue, 0 to 15
using Colours = std::array<Colour, 3>;    // opposite faces share one, because you never see both
enum { X, Y, Z };

const Colours WARM  = {{{15, 5, 4}, {15, 9, 2}, {15, 14, 5}}};   // red, orange, yellow
const Colours COOL  = {{{4, 9, 15}, {5, 13, 6}, {13, 6, 15}}};   // blue, green, purple
const Point   LIGHT = {-0.4, 0.5, 0.77};  // the direction the light comes from, one unit long

// Each face is four corner numbers, anticlockwise when you look at it from outside, and a colour.
// A face on the far side comes out clockwise on the screen, so the GPU doesn't draw it.
const int FACES[6][5] = {
    {3, 1, 5, 7, 0}, {6, 4, 0, 2, 0},     // front and back
    {7, 5, 4, 6, 1}, {2, 0, 1, 3, 1},     // right and left
    {2, 3, 7, 6, 2}, {1, 0, 4, 5, 2},     // top and bottom
};

const double PI = 3.14159265358979323846;

// ---------------------------------------------------------------- moving the cubes

// Turn a cube, or anything else that's made of points, from axis a towards axis b.
template <typename Shape>
Shape turn(Shape shape, double degrees, int a, int b) {
    double c = std::cos(degrees * (PI / 180)), s = std::sin(degrees * (PI / 180));
    for (Point& p : shape) {
        double old_a = p[a], old_b = p[b];
        p[a] = c * old_a - s * old_b;
        p[b] = s * old_a + c * old_b;
    }
    return shape;
}

// One cube in the middle of the scene, turned by some degrees.
Cube spin(double degrees, double lean, double size) {
    Cube cube;
    for (int i = 0; i < 8; i++)           // the three bits of i pick left/right, down/up and far/near
        cube[i] = {(i & 4 ? 0.5 : -0.5) * size, (i & 2 ? 0.5 : -0.5) * size, (i & 1 ? 0.5 : -0.5) * size};
    cube = turn(cube, 45, X, Y);          // tip it onto an edge,
    cube = turn(cube, 30, Y, Z);          // then nearly onto a corner
    cube = turn(cube, degrees, Z, X);     // spin it
    return turn(cube, lean, X, Y);        // lean the whole spin over
}

template <typename Shape>
Shape move(Shape shape, double x, double y, double z) {
    for (Point& p : shape) { p[X] += x; p[Y] += y; p[Z] += z; }
    return shape;
}

// ---------------------------------------------------------------- from 3D to triangles

struct ScreenPoint { int x, y, z; };      // z is the depth: 1 is nearest, 65534 is furthest

ScreenPoint to_screen(const Point& corner, double far) {
    double distance = DISTANCE - corner[Z];
    ScreenPoint p;
    p.x = std::lrint(WIDTH  / 2 + ZOOM * corner[X] / distance);   // twice as far looks half the size
    p.y = std::lrint(HEIGHT / 2 - ZOOM * corner[Y] / distance);   // minus: y goes down on a screen
    // The depth uses 1/distance, because that's what changes evenly from pixel to pixel
    p.z = std::lrint(1 + 65533 * (1 / NEAR - 1 / distance) / (1 / NEAR - 1 / far));
    // A corner may be off the screen, because the GPU only draws the part that's on it. But it has to fit into 10 bits.
    if (p.x < -512 || p.x > 511 || p.y < -512 || p.y > 511) throw std::runtime_error("A corner is too far off the screen");
    if (p.z < 1 || p.z > 65534) throw std::runtime_error("A corner is too near or too far away");
    return p;
}

// Make a face darker the more it's turned away from the light. a, b and c are its corners.
uint32_t shade(const Colour& colour, const Point& a, const Point& b, const Point& c) {
    Point u, v;
    for (int i = 0; i < 3; i++) { u[i] = b[i] - a[i]; v[i] = c[i] - a[i]; }
    Point out = {u[Y] * v[Z] - u[Z] * v[Y], u[Z] * v[X] - u[X] * v[Z], u[X] * v[Y] - u[Y] * v[X]};
    double length = std::sqrt(out[X] * out[X] + out[Y] * out[Y] + out[Z] * out[Z]);
    double facing = (out[X] * LIGHT[X] + out[Y] * LIGHT[Y] + out[Z] * LIGHT[Z]) / length;
    double brightness = 0.35 + 0.65 * std::max(0.0, facing);

    uint32_t result = 0;
    for (int channel : colour) result = result << 4 | uint32_t(std::lrint(channel * brightness));
    return result;
}

// Work out how the depth changes per pixel, and put everything in the form that the GPU wants.
Triangle make_triangle(ScreenPoint a, ScreenPoint b, ScreenPoint c, uint32_t colour) {
    int64_t area  = int64_t(c.x - a.x) * (b.y - a.y) - int64_t(c.y - a.y) * (b.x - a.x);
    int64_t right = int64_t(c.y - b.y) * a.z + int64_t(a.y - c.y) * b.z + int64_t(b.y - a.y) * c.z;
    int64_t down  = int64_t(b.x - c.x) * a.z + int64_t(c.x - a.x) * b.z + int64_t(a.x - b.x) * c.z;

    Triangle t = {};
    t.x0 = a.x;  t.y0 = a.y;
    t.x1 = b.x;  t.y1 = b.y;
    t.x2 = c.x;  t.y2 = c.y;
    t.z0 = a.z * 4096;                    // 12 bits for the part after the point
    if (area != 0) {
        t.z_right = 4096 * right / area;
        t.z_down  = 4096 * down  / area;
    }
    t.colour = colour;
    return t;
}

// Add the 12 triangles of one cube to the list, two for each face.
void add_cube(std::vector<Triangle>& list, const Cube& cube, const Colours& colours, double far = FAR) {
    for (const auto& face : FACES) {
        const Point &a = cube[face[0]], &b = cube[face[1]], &c = cube[face[2]], &d = cube[face[3]];
        uint32_t colour = shade(colours[face[4]], a, b, c);
        list.push_back(make_triangle(to_screen(a, far), to_screen(b, far), to_screen(c, far), colour));
        list.push_back(make_triangle(to_screen(a, far), to_screen(c, far), to_screen(d, far), colour));
    }
}

// Every triangle of a picture with two cubes. They circle round each other and spin in opposite
// directions, and each time they pass, one cuts through the other.
std::vector<Triangle> two_cubes(int picture) {
    double time  = double(picture % PICTURES) / PICTURES;    // 0 to 1, for one full turn
    double angle = 2 * PI * time;
    double x = 1.15 * std::cos(angle), z = 0.3 * std::sin(angle);

    std::vector<Triangle> list;
    add_cube(list, move(spin(360 * time, 25, SIZE), x, 0, z), WARM);
    add_cube(list, move(spin(60 - 360 * time, -25, SIZE), -x, 0, -z), COOL);
    return list;
}

// A colour from the rainbow. 0 is red, 1/3 is green, 2/3 is blue, and 1 is red again.
Colour rainbow(double place) {
    Colour colour;
    for (int i = 0; i < 3; i++) {
        double away = std::fabs(std::remainder(place - i / 3.0, 1.0));   // from pure red, green or blue
        colour[i] = std::lrint(4 + 11 * std::clamp(2 - 6 * away, 0.0, 1.0));
    }
    return colour;
}

// Every triangle of a picture with any other number of cubes. They stand in a ring that turns, in
// the colours of the rainbow. We look at the ring from above, so its far side is higher on the screen.
std::vector<Triangle> ring_of_cubes(int picture, int cubes) {
    double time = double(picture % PICTURES) / PICTURES;
    double size = std::min(0.65, 6.0 / cubes);         // with more cubes, each one has less room

    std::vector<Triangle> list;
    for (int i = 0; i < cubes; i++) {
        double place = double(i) / cubes;              // where it is in the ring and in the rainbow
        double angle = 2 * PI * (place + time);
        double x = 1.8 * std::cos(angle), y = 0.3 - 0.65 * std::sin(angle), z = 1.4 * std::sin(angle);
        int    direction = i % 2 ? 1 : -1;             // neighbours spin in opposite directions
        Cube   cube = spin(360 * (place + direction * time), direction * 25, size);
        add_cube(list, move(cube, x, y, z), {rainbow(place), rainbow(place + 0.05), rainbow(place + 0.1)});
    }
    return list;
}

// The same cubes, but they don't get smaller when there are more of them, so this is a lot of work for
// the GPU. They sit all around a ball that turns. From one cube to the next it's a bit further down and
// 0.618 of the way round, because that spreads them evenly.
std::vector<Triangle> ball_of_cubes(int picture, int cubes) {
    double time = double(picture % PICTURES) / PICTURES;

    std::vector<Triangle> list;
    for (int i = 0; i < cubes; i++) {
        double place  = (i + 0.5) / cubes;             // where it is from top to bottom, and in the rainbow
        double height = 1 - 2 * place;                 // 1 is the top of the ball and -1 the bottom
        double radius = std::sqrt(1 - height * height);
        double angle  = 2 * PI * (0.618 * i + time);
        double x = 1.75 * radius * std::cos(angle), z = 1.3 * radius * std::sin(angle);
        double y = 0.95 * height - 0.25 * radius * std::sin(angle);
        int    direction = i % 2 ? 1 : -1;             // neighbours spin in opposite directions
        Cube   cube = spin(360 * (place + direction * time), direction * 25, 0.6);
        add_cube(list, move(cube, x, y, z), {rainbow(place), rainbow(place + 0.05), rainbow(place + 0.1)});
    }
    return list;
}

// ---------------------------------------------------------------- the sphere

// A sphere made of 80 flat triangles, 1 from the middle to every corner. It starts as a solid with 20 equal
// triangles. Each of them is split into four, and the new corners are pushed out as far as the old ones.
std::vector<Face> make_sphere() {
    auto push_out = [](Point p) {
        double length = std::hypot(p[X], p[Y], p[Z]);
        for (double& value : p) value /= length;
        return p;
    };
    auto between = [&](const Point& a, const Point& b) {
        return push_out({(a[X] + b[X]) / 2, (a[Y] + b[Y]) / 2, (a[Z] + b[Z]) / 2});
    };
    auto next_to = [](const Point& a, const Point& b) {       // neighbours in the first solid are 2 apart
        return std::fabs(std::hypot(a[X] - b[X], a[Y] - b[Y], a[Z] - b[Z]) - 2) < 0.01;
    };

    // The 12 corners of the first solid
    const double GOLDEN = (1 + std::sqrt(5.0)) / 2;
    std::vector<Point> corners;
    for (double a : {-1.0, 1.0})
        for (double b : {-GOLDEN, GOLDEN}) corners.insert(corners.end(), {{0, a, b}, {a, b, 0}, {b, 0, a}});

    // Every three corners that are next to each other make one of its 20 triangles
    std::vector<Face> sphere;
    for (const Point& a : corners) for (const Point& b : corners) for (const Point& c : corners) {
        if (!(a < b && a < c) || !next_to(a, b) || !next_to(b, c) || !next_to(c, a)) continue;   // a < ...: take each one once
        // Only the order that's anticlockwise when you look at it from outside, like the faces of a cube
        if (a[X] * (b[Y] * c[Z] - b[Z] * c[Y]) + a[Y] * (b[Z] * c[X] - b[X] * c[Z]) + a[Z] * (b[X] * c[Y] - b[Y] * c[X]) < 0) continue;
        Point ab = between(a, b), bc = between(b, c), ca = between(c, a);
        Point A = push_out(a), B = push_out(b), C = push_out(c);
        sphere.insert(sphere.end(), {{A, ab, ca}, {ab, B, bc}, {ca, bc, C}, {ab, bc, ca}});
    }
    return sphere;
}

// Every triangle of a picture with the sphere. Behind it, a big cube flies in a figure of eight. It goes over
// all four edges of the screen, and on the left it leaves the screen completely.
std::vector<Triangle> sphere_and_cube(int picture) {
    static const std::vector<Face> SPHERE = make_sphere();
    double time  = double(picture % (2 * PICTURES)) / (2 * PICTURES);    // twice as slow as the other scenes
    double angle = 2 * PI * time;

    std::vector<Triangle> list;
    double x = 8.2 * std::cos(angle) - 2.6, y = 3.4 * std::sin(2 * angle);
    add_cube(list, move(spin(720 * time, 25, 4.2), x, y, -4), COOL, VERY_FAR);

    for (Face face : SPHERE) {
        double place = std::atan2(face[0][Z] + face[1][Z] + face[2][Z], face[0][X] + face[1][X] + face[2][X]) / (2 * PI);
        for (Point& p : face) for (double& value : p) value *= 0.85;     // how big the sphere is
        face = move(turn(turn(face, 720 * time, Z, X), -20, X, Y), 0, 0, 0.9);
        uint32_t colour = shade(rainbow(place), face[0], face[1], face[2]);     // the rainbow goes once round it
        list.push_back(make_triangle(to_screen(face[0], VERY_FAR), to_screen(face[1], VERY_FAR), to_screen(face[2], VERY_FAR), colour));
    }
    return list;
}

// ---------------------------------------------------------------- text

// The GPU only knows triangles. So every letter is a few straight strokes, like on a calculator, and
// every stroke is a rectangle made of two triangles. The numbers are pixels, counted from the top
// left corner of the letter. A letter is 7 pixels wide and 12 high.
struct Stroke { int left, top, right, bottom; };

const Stroke TOP    = {0,  0, 6,  1}, UPPER_LEFT  = {0, 0, 1,  6}, LEFT  = {0, 0, 1, 11},
             MIDDLE = {0,  5, 6,  6}, UPPER_RIGHT = {5, 0, 6,  6}, RIGHT = {5, 0, 6, 11},
             BOTTOM = {0, 10, 6, 11}, LOWER_LEFT  = {0, 5, 1, 11}, LOWER_RIGHT = {5, 5, 6, 11};

const std::map<char, std::vector<Stroke>> FONT = {
    {'0', {TOP, LEFT, RIGHT, BOTTOM}},
    {'1', {RIGHT}},
    {'2', {TOP, UPPER_RIGHT, MIDDLE, LOWER_LEFT, BOTTOM}},
    {'3', {TOP, MIDDLE, RIGHT, BOTTOM}},
    {'4', {UPPER_LEFT, MIDDLE, RIGHT}},
    {'5', {TOP, UPPER_LEFT, MIDDLE, LOWER_RIGHT, BOTTOM}},
    {'6', {TOP, LEFT, MIDDLE, LOWER_RIGHT, BOTTOM}},
    {'7', {TOP, RIGHT}},
    {'8', {TOP, LEFT, MIDDLE, RIGHT, BOTTOM}},
    {'9', {TOP, UPPER_LEFT, MIDDLE, RIGHT, BOTTOM}},
    {'F', {TOP, LEFT, MIDDLE}},
    {'P', {TOP, LEFT, MIDDLE, UPPER_RIGHT}},
    {'S', {TOP, UPPER_LEFT, MIDDLE, LOWER_RIGHT, BOTTOM}},
    {'m', {{0, 4, 7, 5}, {0, 4, 1, 11}, {3, 4, 4, 11}, {6, 4, 7, 11}}},    // small letters start 4 lower
    {'s', {{0, 4, 5, 5}, {0, 4, 1, 8}, {0, 7, 5, 8}, {4, 7, 5, 11}, {0, 10, 5, 11}}},
    {'.', {{0, 10, 1, 11}}},
};
const int MOST_TEXT = 104;      // triangles in "888 FPS  88.8 ms", the longest text we need

// Add a line of white text. x and y are its top left corner. Its depth is 0, so nothing covers it.
void add_text(std::vector<Triangle>& list, const std::string& text, int x, int y) {
    for (char letter : text) {
        int  width = letter == ' ' ? 3 : 0;
        auto found = FONT.find(letter);
        if (found != FONT.end()) for (const Stroke& s : found->second) {
            // the four corners, anticlockwise like the faces of a cube
            ScreenPoint a = {x + s.left,  y + s.top,    0}, b = {x + s.left,  y + s.bottom, 0},
                        c = {x + s.right, y + s.bottom, 0}, d = {x + s.right, y + s.top,    0};
            list.push_back(make_triangle(a, b, c, 0xFFF));
            list.push_back(make_triangle(a, c, d, 0xFFF));
            width = std::max(width, s.right + 1);
        }
        x += width + 2;
    }
}

// ---------------------------------------------------------------- the program

volatile std::sig_atomic_t stop = 0;      // Ctrl+C sets this to 1

int main(int count, char** words) try {
    // What you typed after ./cube
    int  cubes = 2, print = 0;
    bool fast = false, big = false, sphere = false;
    std::string gpu_name = "tile_gpu2";
    for (int i = 1; i < count; i++) {
        std::string word = words[i];
        if (word == "--fast") fast = true;
        else if (word == "--big") big = true;
        else if (word == "sphere") sphere = true;
        else if (word == "--gpu" && i + 1 < count) gpu_name = words[++i];
        else if (word == "1080p") {
            load_fpga("test_1080p.bin");
            std::cout << "The test picture is on. The two switches on the board choose what it is:\n"
                         "  both down    1080p at 30 Hz\n"
                         "  SW0 up       1080p at 25 Hz\n"
                         "  SW1 up       1080p at 24 Hz\n"
                         "  both up      720p at 60 Hz" << std::endl;
            return 0;
        }
        else if (word == "--print") print = i + 1 < count ? std::stoi(words[++i]) : 1;
        else if (std::isdigit(static_cast<unsigned char>(word[0]))) cubes = std::stoi(word);
        else throw std::runtime_error("I don't know " + word + ". Try: ./cube 10, or ./cube 10 --fast");
    }
    const int MOST = Gpu::MAX_TRIANGLES / 12;     // a cube is 12 triangles
    if (cubes < 1 || cubes > MOST) throw std::runtime_error("It has to be 1 to " + std::to_string(MOST) + " cubes");

    auto make_scene = [cubes, big, sphere](int picture) {
        if (sphere) return sphere_and_cube(picture);
        if (big) return ball_of_cubes(picture, cubes);
        return cubes == 2 ? two_cubes(picture) : ring_of_cubes(picture, cubes);
    };

    if (print > 0) {
        Gpu gpu(false);
        for (int i = 0; i < print; i++) gpu.draw(make_scene(i));
        return 0;
    }

    load_fpga(gpu_name + ".bin");
    Gpu gpu(true);
    std::signal(SIGINT, [](int) { stop = 1; });
    size_t triangles = make_scene(0).size();
    std::cout << (sphere ? "A sphere and a big cube are" : cubes == 1 ? "1 cube is" : std::to_string(cubes) + " cubes are")
              << " spinning on " << gpu_name << ", with " << triangles << " triangles in every picture. Press Ctrl+C to stop." << std::endl;

    bool text_fits = triangles + MOST_TEXT <= Gpu::MAX_TRIANGLES;
    if (!text_fits) std::cout << "(The GPU's triangle list is too full for the text at the top.)" << std::endl;

    using Clock = std::chrono::steady_clock;
    auto        last_time  = Clock::now();
    uint32_t    last_count = gpu.pictures();
    std::string text;                              // stays empty for the first second

    for (int picture = 0; !stop; picture++) {
        std::vector<Triangle> list = make_scene(picture);
        if (text_fits) add_text(list, text, 10, 8);
        gpu.draw(list, !fast);
        if (Clock::now() - last_time < std::chrono::seconds(1)) continue;

        // Once a second, work out the two numbers. First, how many pictures were finished?
        gpu.wait();
        auto     now      = Clock::now();
        uint32_t pictures = gpu.pictures();
        double   fps      = (pictures - last_count) / std::chrono::duration<double>(now - last_time).count();
        last_time  = now;
        last_count = pictures + (fast ? 0 : 1);    // you don't see the extra picture below, so don't count it

        // Then, how long does the GPU need for one? It counts its clocks until it swaps the pictures,
        // and that includes the wait for the monitor. So draw the same picture again without waiting.
        // Nothing on the screen changes, so you don't see that.
        gpu.draw(list, false);
        gpu.wait();
        double ms = gpu.last_clocks() / Gpu::CLOCKS_PER_MS;

        char line[32];
        std::snprintf(line, sizeof line, "%.0f FPS  %.1f ms", fps, ms);
        text = line;
        if (gpu.dram_reads() == 0)
            std::printf("\r%6.1f pictures a second. The GPU draws one in %.2f ms (%u clocks). ", fps, ms, gpu.last_clocks());
        else
            std::printf("\r%6.1f pictures a second, %.2f ms each. %u DRAM reads, %.1f clocks each. ", fps, ms,
                        gpu.dram_reads(), double(gpu.dram_waited()) / gpu.dram_reads());
        std::fflush(stdout);
    }
    gpu.wait();
    std::cout << "\nStopped. The last picture stays on the monitor." << std::endl;
    if (gpu.dram_failed()) std::cout << "Something is wrong: the DRAM refused a read or a write." << std::endl;
    if (gpu.late_rows()) std::cout << "Something is wrong: " << gpu.late_rows() << " rows came too late for the monitor." << std::endl;
} catch (const std::exception& problem) {
    std::cerr << problem.what() << std::endl;
    return 1;
}
