#!/bin/bash
# Repeats the simulations behind the report, and checks that the results are still the same as the stored ones.
# It needs Verilator and a C++ compiler, and takes about a minute. Everything it makes goes into build/report/.
#   bash report/make/simulate.sh
cd "$(dirname "$0")" || exit 1
export LC_ALL=C                                 # so that the files are in the same order everywhere
HERE=$PWD; RTL=$PWD/../../rtl; TB=$PWD/../../tb; OUT=$PWD/../../build/report; failed=0
mkdir -p "$OUT/lists" "$OUT/changed" || exit 1
fail() { echo "FAIL: $*"; failed=1; }

# 1. The triangle lists of all scenes, from the program that runs on the board
c++ -std=c++17 -O2 -ffp-contract=off -Wno-return-type scenes.cpp -o "$OUT/scenes" && "$OUT/scenes" "$OUT/lists" || exit 1
cd "$OUT/lists" || exit 1
SCENES=$(ls | sed -n 's/\.txt$//p' | grep -E '^(big|small|sphere)' | grep -vE '^big_1[1-6]_')
CROSSOVER=$(ls | sed -n 's/\.txt$//p' | grep -E '^big_1[1-6]_')
TURN="turn_0 turn_1 turn_2 turn_3"
CHECKED="big_20_text big_40_text big_70_text small_10_text small_70_text sphere_text"
PICTURES="small_10_plain small_70_plain big_70_plain sphere_plain"
DRAM="big_1_text big_5_text big_10_text big_20_text big_30_text big_40_text big_50_text big_60_text big_70_text small_2_text small_10_text small_40_text small_70_text sphere_text round_0 round_1 round_2 round_3 round_4 round_5"
cd "$HERE" || exit 1

# 2. Build six simulations: all three versions together, the same with the sorter's check in the basic version, both again
#    with the pictures in a pretend DRAM, and one each for the timing diagrams and for the pictures
for file in gpu.sv gpu_dram.sv; do patch -s -o "$OUT/changed/$file" "$RTL/$file" back_face_check.diff || exit 1; done
build() {                                       # build <testbench> <folder for the program> <where modules can be>...
  local testbench=$1 to=$OUT/$2 where=(); shift 2
  for folder in "$@"; do where+=(-y "$folder"); done
  verilator --binary --quiet -j 4 -O3 --timescale 1ns/1ps -Wno-WIDTHEXPAND "${where[@]}" --top-module "$testbench" \
    --Mdir "$to" -o sim "$HERE/$testbench.sv" > "$to.log" 2>&1 || { rm -f "$to/sim"; cat "$to.log"; }
}
build tb_three three "$RTL" & build tb_three with_check "$OUT/changed" "$RTL" &
build tb_dram dram "$RTL" "$TB" & build tb_dram dram_check "$OUT/changed" "$RTL" "$TB" &
build tb_trace trace "$RTL" & build tb_pics pics "$RTL" & wait
for program in three with_check dram dram_check trace pics; do [ -x "$OUT/$program/sim" ] || { echo "FAIL: $program wasn't built"; exit 1; }; done

# 3. Run them, up to 8 at the same time
{ for scene in $SCENES $CROSSOVER $TURN; do echo "three $scene"; done
  for scene in $CHECKED; do echo "with_check $scene"; done
  for scene in $DRAM; do echo "dram $scene"; done
  echo "dram_check big_70_text"
  echo "trace small_2_plain"
  for scene in $PICTURES; do echo "pics $scene"; done; } |
  (cd "$OUT/lists" && xargs -P 8 -n 2 sh -c '../"$0"/sim +scene="$1" +verilator+quiet > ../"$0"/"$1".txt')

# 4. Every version prints one line for every picture. Look for wrong pixels, and compare with the stored results.
check() {                                       # check <program> <scenes> <pictures> <what it is> [stored results] [column of the wrong pixels]
  local new=$OUT/$1.new lines wrong; for scene in $2; do grep '^R ' "$OUT/$1/$scene.txt"; done > "$new"
  lines=$(wc -l < "$new"); wrong=$(awk -v c="${6:-15}" '{ n += $c } END { print n + 0 }' "$new")
  if [ "$lines" -ne $(($3 * 3)) ] || [ "$wrong" -ne 0 ]; then fail "$4: $((lines / 3)) of $3 pictures, $wrong wrong pixels"
  elif [ -n "$5" ] && ! cmp -s "$new" "$5"; then fail "$4: the results are different from $5"
  else echo "PASS: $4: $3 pictures, and all three versions draw the same ones${5:+. The results are the same as in $5}"; fi
}
check three "$SCENES"     600 "25 scenes, without and with the FPS text" results.txt
check three "$CROSSOVER"  144 "11 to 16 big cubes" crossover.txt
check three "$TURN"       360 "two spinning cubes, one full turn"
check with_check "$CHECKED" 72 "with the sorter's check in the basic version"
check dram "$DRAM"        288 "14 scenes and a whole round of the sphere scene, with the pictures in a pretend DRAM" results_dram.txt 12
check dram_check big_70_text 12 "70 big cubes in a pretend DRAM, with the sorter's check in the basic version" "" 12
awk '$5 == 0' "$OUT/with_check.new" | cmp -s - with_check.txt || fail "the basic version with the check: the results are different from with_check.txt"
awk '$5 == 0' "$OUT/dram_check.new" | cmp -s - with_check_dram.txt || fail "the basic version with DRAM and the check: the results are different from with_check_dram.txt"
awk '{ n[$2]++; ms[$2] += $6 / 52500 } END { for (s in n) printf "        %-14s %5.2f ms\n", s, ms[s] / n[s] }' with_check.txt | sort

# 5. The files for the figures
mkdir -p "$OUT/waves" && mv "$OUT/lists/basic.txt" "$OUT/lists/tile2.txt" "$OUT/lists/depths.txt" "$OUT/waves/" || fail "the recorded signals are missing"
for scene in $PICTURES; do [ -s "$OUT/lists/$scene.hex" ] && [ -s "$OUT/lists/$scene.counts" ] || fail "the picture of $scene is missing"; done

[ $failed = 0 ] && echo "Everything is the same as in the report. figures.py and tiles.py can now draw the figures again."
exit $failed
