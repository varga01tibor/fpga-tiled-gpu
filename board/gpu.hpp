// Talks to the GPU on the FPGA.
//
// The CPU sees the FPGA as 64 KB of memory at address 0x40000000, so sending it something is
// just writing to an address. rtl/cpu_port.sv has the same list of addresses.
#pragma once

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <stdexcept>
#include <string>
#include <vector>

#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>

#include "dram.hpp"

// One triangle: eight words of 32 bits, in the order that cpu_port.sv expects.
struct Triangle {
    int16_t  x0, y0, x1, y1, x2, y2;   // the corners, in pixels
    int32_t  z0;                       // the depth at the first corner, times 4096
    int32_t  z_right, z_down;          // how much the depth changes per pixel, times 4096
    uint32_t colour;                   // 0xRGB, 4 bits each
    uint32_t spare;                    // not used, but it makes a triangle exactly 32 bytes
};
static_assert(sizeof(Triangle) == 32, "a triangle must be 32 bytes");

class Gpu {
public:
    static constexpr size_t MAX_TRIANGLES = 1024;
    static constexpr double CLOCKS_PER_MS = 52500;    // the GPU's clock is 52.5 MHz

    // Pass false to print every write instead of doing it. That's how the simulation gets
    // exactly what the board would get.
    explicit Gpu(bool on_the_board) {
        if (!on_the_board) return;

        fpga = map_memory(0x40000000, 0x10000);
        if (read(NAME) != 0x47505531) throw std::runtime_error("The FPGA doesn't hold the GPU design");

        // Some designs keep their pictures in the DRAM. This register says how much they need, and
        // it takes the address. All other designs say 0.
        if (uint32_t bytes = read(DRAM)) {
            uint32_t address = get_dram(bytes);
            dram_port_64_bits(0xF8008000);             // the first port, where the GPU writes
            if (read(DRAM_STATUS) & 4)                 // not every design has the second one, for the monitor
                dram_port_64_bits(0xF8009000);
            std::ofstream(DRAM_IN_USE) << "yes\n";     // for stop_dram
            write(DRAM, address);
        }
    }

    // A design that uses the DRAM has to stop before the FPGA gets a new one. If it were cut off in
    // the middle of a transfer, the DRAM's port could wait forever for the rest of it.
    static void stop_dram() {
        if (!std::ifstream(DRAM_IN_USE)) return;
        Gpu gpu;
        gpu.wait();                                 // it may still be drawing for a program that crashed
        gpu.write(DRAM, 0);
        usleep(1000);
        if (!(gpu.read(DRAM_STATUS) & 1)) throw std::runtime_error("The FPGA doesn't stop using the DRAM. Please switch the board off and on.");
        std::remove(DRAM_IN_USE);
    }

    // Send a list of triangles and start drawing it. If the GPU is still busy with the last
    // picture, this waits first.
    void draw(const std::vector<Triangle>& list, bool wait_for_monitor = true) {
        if (list.size() > MAX_TRIANGLES) throw std::runtime_error("Too many triangles");
        wait();
        uint32_t address = 0;
        for (const Triangle& triangle : list) {
            uint32_t words[8];
            std::memcpy(words, &triangle, sizeof words);
            for (int i = 0; i < 7; i++) write(address + 4 * i, words[i]);
            address += sizeof(Triangle);
        }
        write(COUNT, list.size());
        write(START, wait_for_monitor ? 1 : 3);
    }

    void wait() const {
        for (int tries = 0; fpga && read(START); tries++) {
            if (tries == 100000)      // that's at least 2 seconds
                throw std::runtime_error("The GPU doesn't finish its picture. If that happens again, switch the board off and on.");
            usleep(20);
        }
    }

    uint32_t pictures() const { return read(PICTURES); }      // how many it has finished
    uint32_t last_clocks() const { return read(CLOCKS); }     // from the start of the last one to its swap

    // Only for designs that use the DRAM, the others say 0
    uint32_t dram_reads() const { return read(DRAM_READS); }        // how often the GPU read for the last picture
    uint32_t dram_waited() const { return read(DRAM_WAITED); }      // how many clocks it waited for all of them
    bool     late_rows() const { return read(DRAM_STATUS) >> 16; }  // a row came too late for the monitor
    bool     dram_failed() const { return read(DRAM_STATUS) & 2; }  // the DRAM has refused something

private:
    enum Register : uint32_t { START = 0x8000, COUNT = 0x8004, PICTURES = 0x8008, CLOCKS = 0x800C, NAME = 0x8010,
                               DRAM = 0x8014, DRAM_STATUS = 0x8018, DRAM_READS = 0x801C, DRAM_WAITED = 0x8020 };
    static constexpr const char* DRAM_IN_USE = "/run/gpu_uses_dram";   // /run is empty again after switching the board off

    // volatile tells the compiler to really do every read and write, in this order. Without it,
    // it would think that nobody looks at these addresses, and leave some of them out.
    volatile uint32_t* fpga = nullptr;

    // Only for stop_dram: talk to the design that's there, without starting anything
    Gpu() : fpga(map_memory(0x40000000, 0x10000)) {}

    // /dev/mem is all of the CPU's addresses as one big file. mmap gives us a piece of it as a
    // pointer. O_SYNC means that nothing may be kept back in the CPU's cache.
    static volatile uint32_t* map_memory(uint32_t address, size_t bytes) {
        int file = open("/dev/mem", O_RDWR | O_SYNC);
        if (file < 0) throw std::runtime_error("Can't open /dev/mem. Did you start this with sudo?");
        void* memory = mmap(nullptr, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, file, address);
        close(file);
        if (memory == MAP_FAILED) throw std::runtime_error("Can't reach the FPGA's memory");
        return static_cast<volatile uint32_t*>(memory);
    }

    // Each of the chip's DRAM ports can move 32 or 64 bits at a time. Ours move 64, and the chip starts
    // like that. But another program may have changed it, so make sure. Bit 0 of these two means 32 bits.
    static void dram_port_64_bits(uint32_t settings) {
        volatile uint32_t* port = map_memory(settings, 0x1000);
        if (port[0x00 / 4] & 1) port[0x00 / 4] = port[0x00 / 4] & ~1u;    // reading
        if (port[0x14 / 4] & 1) port[0x14 / 4] = port[0x14 / 4] & ~1u;    // writing
        munmap(const_cast<uint32_t*>(port), 0x1000);
    }

    uint32_t read(uint32_t address) const { return fpga ? fpga[address / 4] : 0; }

    void write(uint32_t address, uint32_t value) {
        if (fpga) fpga[address / 4] = value;
        else std::printf("%04x %08x\n", address, value);
    }
};

// Load a design into the FPGA. Linux does the work: the file has to be in /lib/firmware, and
// writing its name to fpga_manager starts it. PYNQ's own Python code does the same.
inline void load_fpga(const std::string& path) {
    std::ifstream from(path, std::ios::binary);
    if (!from) throw std::runtime_error("Can't find " + path);
    Gpu::stop_dram();
    std::ofstream to("/lib/firmware/triangle-gpu.bin", std::ios::binary);
    to << from.rdbuf();
    to.close();                                         // Linux won't load a file that's still open
    if (!to) throw std::runtime_error("Can't write to /lib/firmware. Did you start this with sudo?");

    const std::string manager = "/sys/class/fpga_manager/fpga0/";
    std::ofstream(manager + "flags") << "0";            // 0 = replace the whole design
    std::ofstream name(manager + "firmware");
    if (!(name << "triangle-gpu.bin") || !name.flush())
        throw std::runtime_error("The FPGA didn't accept " + path);
    usleep(10000);                                      // its clocks need a moment to get steady
}
