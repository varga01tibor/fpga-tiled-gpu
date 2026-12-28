// Gets a piece of the board's DRAM for the FPGA.
//
// The FPGA needs memory that's all in one piece, and it needs to know the real address. The memory a
// program normally gets is neither: Linux gives it out in small pages from all over the DRAM, and
// the program only sees made-up addresses. But a driver called zocl can do it. PYNQ's own Python code
// gets its memory from it too.
//
// When the program that asked for memory ends, Linux takes the memory back and uses it for something
// else. The FPGA doesn't know that, and it would go on reading and writing there. So a small helper
// asks for the memory. It stays in the background until the board is switched off, even when our
// program ends or crashes.
#pragma once

#include <cerrno>
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <stdexcept>
#include <string>

#include <fcntl.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

namespace zocl {
// What the driver wants to be told, and what it answers. This has to be exactly like in its own
// header: github.com/Xilinx/XRT, 2024.1, src/runtime_src/core/edge/include/zynq_ioctl.h
struct CreateBuffer { uint64_t size; uint32_t buffer; uint32_t flags; };
struct BufferInfo   { uint32_t buffer; uint32_t flags; uint64_t size; uint64_t address; };
struct Version      { int number[3]; size_t name_length; char* name; size_t date_length; char* date;
                      size_t text_length; char* text; };

// All graphics drivers use the letter 'd', and the commands of one special driver start at 0x40
const unsigned long VERSION       = _IOWR('d', 0x00, Version);
const unsigned long CREATE_BUFFER = _IOWR('d', 0x40 + 0, CreateBuffer);
const unsigned long BUFFER_INFO   = _IOWR('d', 0x40 + 5, BufferInfo);

// Find the driver. It's one of the files /dev/dri/renderD128, renderD129 and so on.
inline int find() {
    for (int number = 128; number < 136; number++) {
        int file = open(("/dev/dri/renderD" + std::to_string(number)).c_str(), O_RDWR);
        if (file < 0) continue;
        char    name[16] = "";
        Version version  = {};
        version.name        = name;
        version.name_length = sizeof name - 1;
        if (ioctl(file, VERSION, &version) == 0 && std::strcmp(name, "zocl") == 0) return file;
        close(file);
    }
    return -1;
}
}  // namespace zocl

// What the helper tells us. If it didn't work, address is 0 and problem says why.
struct Dram { uint32_t address; uint32_t bytes; char problem[120]; };

// The helper's job. It never comes back from here.
[[noreturn]] inline void dram_helper(uint32_t bytes, int answer_to) {
    Dram dram = {0, bytes, ""};
    int  driver = zocl::find();
    if (driver < 0 && std::system("modprobe zocl 2>/dev/null") == 0) driver = zocl::find();

    zocl::CreateBuffer create = {bytes, 0, 0};
    zocl::BufferInfo   info   = {};
    if (driver < 0) std::snprintf(dram.problem, sizeof dram.problem, "Linux has no zocl driver (no /dev/dri/renderD128)");
    else if (ioctl(driver, zocl::CREATE_BUFFER, &create) != 0)
        std::snprintf(dram.problem, sizeof dram.problem, "the zocl driver said no to %u bytes: %s", bytes, std::strerror(errno));
    else {
        info.buffer = create.buffer;
        if (ioctl(driver, zocl::BUFFER_INFO, &info) != 0)
            std::snprintf(dram.problem, sizeof dram.problem, "the zocl driver doesn't say where the memory is: %s", std::strerror(errno));
        else if (info.address == 0 || info.address % 4096 != 0 || info.address + bytes > 0x20000000)
            std::snprintf(dram.problem, sizeof dram.problem, "the zocl driver gave a strange address: %llx", (unsigned long long)info.address);
        else dram.address = info.address;
    }
    if (write(answer_to, &dram, sizeof dram) != sizeof dram || dram.address == 0) _exit(1);

    // Stay here with the memory. setsid means that this doesn't end with the terminal.
    std::ofstream("/proc/self/comm") << "gpu_dram";     // the name of this process, for get_dram below
    setsid();
    std::signal(SIGINT, SIG_IGN);
    std::signal(SIGHUP, SIG_IGN);
    for (int file = 0; file < 64; file++) if (file != driver) close(file);
    while (true) pause();
}

// Get at least this many bytes, and return the real address of the first one
inline uint32_t get_dram(uint32_t bytes) {
    // Is there already a helper with enough memory? It leaves a note in /run, which is empty again
    // after the board was switched off.
    const std::string note = "/run/gpu_dram";
    int      helper = 0;
    uint32_t address = 0, size = 0;
    std::string name;
    std::ifstream(note) >> helper >> address >> size;
    if (helper > 0) std::ifstream("/proc/" + std::to_string(helper) + "/comm") >> name;
    if (name == "gpu_dram") {
        if (size >= bytes) return address;
        kill(helper, SIGTERM);                 // too small. The FPGA doesn't use it now, so give it back.
    }

    // fork makes a second copy of this program, and that one becomes the helper. The pipe brings its answer.
    int pipe_ends[2];
    if (pipe(pipe_ends) != 0) throw std::runtime_error("Can't make a pipe");
    helper = fork();
    if (helper < 0) throw std::runtime_error("Can't start the helper for the DRAM");
    if (helper == 0) dram_helper(bytes, pipe_ends[1]);
    close(pipe_ends[1]);
    Dram dram = {};
    bool answered = read(pipe_ends[0], &dram, sizeof dram) == sizeof dram;
    close(pipe_ends[0]);
    if (!answered) throw std::runtime_error("The helper for the DRAM stopped without an answer");
    if (dram.address == 0) throw std::runtime_error("No DRAM for the FPGA: " + std::string(dram.problem));
    std::ofstream(note) << helper << " " << dram.address << " " << dram.bytes << "\n";
    return dram.address;
}
