#!/bin/bash
# Run this on the board:   bash /boot/gpu/start.sh
# It compiles the C++ code there, loads the FPGA and spins the cubes. sudo is needed because
# only the administrator may talk to the FPGA. The password is the board's own: xilinx
cd "$(dirname "$0")" || exit 1

echo "Compiling cube.cpp (about half a minute)"
g++ -std=c++17 -O2 -o ~/cube cube.cpp || exit 1

# After power-on, the board runs a script of its own that loads another design. Let it finish first,
# or it would replace ours.
while [ "$(systemctl is-active bootpy)" = activating ]; do sleep 1; done

sudo ~/cube "$@"
