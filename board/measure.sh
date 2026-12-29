#!/bin/bash
# Run this on the board:   bash /boot/gpu/measure.sh         the three versions with their pictures in block RAM
#                          bash /boot/gpu/measure.sh dram    the same three with their pictures in the DRAM
# It runs the same 9 scenes on all three versions of the GPU, 6 seconds each, and prints how fast they were.
# That takes about 3 minutes, and half a minute for compiling before that.
# Pictures a second is what you see. The milliseconds are only the drawing, without the wait for the monitor.
cd "$(dirname "$0")" || exit 1

case "$1" in
  "")   VERSIONS="gpu tile_gpu tile_gpu2" ;;
  dram) VERSIONS="gpu_dram tile_gpu_dram tile_gpu2_dram" ;;
  *)    echo "I don't know $1. Try: measure.sh, or measure.sh dram"; exit 1 ;;
esac
for version in $VERSIONS; do
  [ -f "$version.bin" ] || { echo "There is no $version.bin in $PWD"; exit 1; }
done

echo "Compiling cube.cpp (about half a minute)"
g++ -std=c++17 -O2 -o ~/cube cube.cpp || exit 1
# After power-on, the board first loads a design of its own, which would replace ours
while [ "$(systemctl is-active bootpy)" = activating ]; do sleep 1; done

echo "scene      version        pictures/s      ms   clocks"
for scene in "2" "10" "40" "70" "10 --big" "20 --big" "40 --big" "70 --big" "sphere"; do
  for version in $VERSIONS; do
    # The program prints its numbers once a second. The first second also has the start in it, so leave it out.
    # Even the slowest version prints 3 more lines after that. If the program complains about something, show it.
    # shellcheck disable=SC2086
    sudo timeout -s INT 6 ~/cube $scene --gpu $version 2>&1 | tr '\r' '\n' |
      awk -v scene="$scene" -v version=$version '
        NF { last = $0 }
        /pictures a second/ && seen++ { fps += $1; ms += $10; clocks += substr($12, 2); n++ }
        /Something is wrong/ { problem = $0 }
        END { if (n) printf "%-10s %-14s %10.1f %7.2f %8.0f\n", scene, version, fps/n, ms/n, clocks/n
              else   printf "%-10s %-14s no numbers: %s\n", scene, version, last
              if (problem) print "           " problem }'
  done
done
echo "Finished measuring."
