#!/bin/bash
# Run this on the board:   bash /boot/gpu/photos.sh         8 photos of the versions with block RAM
#                          bash /boot/gpu/photos.sh dram    3 photos of the versions with DRAM
# It shows the scenes for the photos in the report. Each one spins for 5 seconds and then stands still, so the
# photo gets sharp. Then press Enter for the next one, or type r and press Enter to see the same one again.
# To start at photo 2:     bash /boot/gpu/photos.sh dram 2
cd "$(dirname "$0")" || exit 1

if [ "$1" = dram ]; then
  shift
  SCENES=("70 --big --gpu gpu_dram"    "70 --big --gpu tile_gpu_dram"    "70 --big --gpu tile_gpu2_dram")
  TITLES=("70 big cubes, basic GPU with DRAM"
          "70 big cubes, tiles with DRAM"
          "70 big cubes, tiles and sorter with DRAM")
else
  SCENES=("10 --gpu tile_gpu2"       "70 --gpu gpu"       "70 --gpu tile_gpu"       "70 --gpu tile_gpu2"
          "70 --big --gpu gpu"       "70 --big --gpu tile_gpu"       "70 --big --gpu tile_gpu2"
          "sphere --gpu tile_gpu2")
  TITLES=("10 cubes. Here the board should be in the picture too"
          "70 small cubes, basic"    "70 small cubes, tiles"         "70 small cubes, tiles and sorter"
          "70 big cubes, basic"      "70 big cubes, tiles"           "70 big cubes, tiles and sorter"
          "the sphere")
fi

echo "Compiling cube.cpp (about half a minute)"
g++ -std=c++17 -O2 -o ~/cube cube.cpp || exit 1
# After power-on, the board first loads a design of its own, which would replace ours
while [ "$(systemctl is-active bootpy)" = activating ]; do sleep 1; done

for ((i = ${1:-1}; i <= ${#SCENES[@]}; i++)); do
  echo
  echo "Photo $i of ${#SCENES[@]}: ${TITLES[i-1]}. It spins for 5 seconds, and then it stands still."
  # shellcheck disable=SC2086
  sudo timeout -s INT 5 ~/cube ${SCENES[i-1]} > /tmp/photo.txt 2>&1
  grep -q Stopped /tmp/photo.txt || { cat /tmp/photo.txt; exit 1; }
  grep "Something is wrong" /tmp/photo.txt
  read -r -p "Take it now, then press Enter (or r and Enter to see it again): " answer
  [ "$answer" = r ] && ((i--))
done
echo "That's all of them. Thank you!"
