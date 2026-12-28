#!/bin/bash
# Run this on the board:   bash /boot/gpu/measure.sh
# It runs the same scenes on all three versions of the GPU, 6 seconds each, and prints how fast they were.
# Pictures a second is what you see. The milliseconds are only the drawing, without the wait for the monitor.
cd "$(dirname "$0")" || exit 1

echo "Compiling cube.cpp (about half a minute)"
g++ -std=c++17 -O2 -o ~/cube cube.cpp || exit 1
# After power-on, the board first loads a design of its own, which would replace ours
while [ "$(systemctl is-active bootpy)" = activating ]; do sleep 1; done

echo "scene      version    pictures/s      ms   clocks"
for scene in "2" "10" "40" "70" "10 --big" "20 --big" "40 --big" "70 --big" "sphere"; do
  for version in gpu tile_gpu tile_gpu2; do
    # The program prints its numbers once a second. The first second also has the start in it, so leave it out.
    # shellcheck disable=SC2086
    sudo timeout -s INT 6 ~/cube $scene --gpu $version 2>&1 | tr '\r' '\n' |
      awk -v scene="$scene" -v version=$version '
        /pictures a second/ && seen++ { fps += $1; ms += $10; clocks += substr($12, 2); n++ }
        END { if (n) printf "%-10s %-10s %10.1f %7.2f %8.0f\n", scene, version, fps/n, ms/n, clocks/n
              else   printf "%-10s %-10s no numbers\n", scene, version }'
  done
done
echo "Finished measuring."
