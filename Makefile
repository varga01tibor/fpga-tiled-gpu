# make run TB=example_bars              build, simulate and make the image
#                                       (then scripts/check_<name>.py checks it, if there is one)
# make run TB=example_bars SIM=icarus   the same, using Icarus
# make run TB=cube                      a video: scripts/make_cube.py writes the triangles of every
#                                       frame first, and the frames become a 60 and a 30 fps MP4
# make run TB=compare                   gpu and tile_gpu side by side in a video, with their trips to memory (about
#                                       a minute). It's older than the report, which counts bytes instead of trips.
# make run TB=board                     everything that goes on the FPGA: board/cube.cpp writes down what the
#                                       CPU sends for 3 pictures, and a monitor checks the HDMI signal.
#                                       GPU=gpu or GPU=tile_gpu does it with another version than tile_gpu2.
# make run TB=dram                      the same with the pictures in the DRAM. GPU=gpu_dram or tile_gpu2_dram
# make fpga                             build board/tile_gpu2.bin for the PYNQ-Z1 (Vivado needs about 6 minutes). This is
#                                       for my Mac, where Vivado runs in Docker. For any other Vivado, the command is
#                                       at the top of board/build.tcl.
# make fpga GPU=gpu                     the same with another GPU: gpu, tile_gpu, gpu_dram or tile_gpu2_dram
# make lint                             picky hints for every module in rtl/. They don't have to be fixed, but errors stop it.
# make clean                            delete everything in build/

TB  ?= example_bars
SIM ?= verilator

# Accept "foo" or "tb_foo".
NAME := $(patsubst tb_%,%,$(TB))
TOP  := tb_$(NAME)
OUT  := build/$(NAME)
OBJ  := build/obj/$(NAME)

# A testbench with a scripts/make_<name>.py makes a video instead of an image.
VIDEO := $(wildcard scripts/make_$(NAME).py)
# scripts/video_<name>.py makes that video if there is one. If not, scripts/to_video.py does.
TO_VIDEO := $(firstword $(wildcard scripts/video_$(NAME).py) scripts/to_video.py)

# Modules are found by name: module foo must be in rtl/foo.sv, or in dram/foo.sv if it needs the DRAM.
# Packages can't be found that way, so they are listed first.
PKGS := $(wildcard rtl/*_pkg.sv)

# Verilator has no "unknown" value, so start every unset register with random bits.
# That way a forgotten reset shows up as garbage instead of a lucky zero.
RANDOM_START := +verilator+rand+reset+2 +verilator+seed+1

# Stop if a signal is read but nothing ever sets it. The random bits could hide that by luck.
NEVER_SET := -Wwarn-UNDRIVEN

# The testbenches for the whole system can try every version of the GPU. Each one has a number there.
GPU_NUMBER :=
ifeq ($(NAME),board)
GPU_NUMBER := $(if $(filter gpu,$(GPU)),0,$(if $(filter tile_gpu,$(GPU)),1,2))
endif
ifeq ($(NAME),dram)
GPU_NUMBER := $(if $(filter tile_gpu2_dram,$(GPU)),1,0)
endif

# Verilator's waveform writer needs the lz4 library. On a Mac, Homebrew keeps it in a folder of its own.
BREW := $(shell brew --prefix 2>/dev/null)
ifneq ($(BREW),)
LZ4  := -CFLAGS -I$(BREW)/include -LDFLAGS "-L$(BREW)/lib -Wl,-no_warn_duplicate_libraries"
endif

.PHONY: run fpga lint clean check-tb

run: check-tb
	@mkdir -p $(OUT) $(OBJ)
	@rm -f $(OUT)/*
	@if [ -n "$(VIDEO)" ]; then .venv/bin/python $(VIDEO) $(OUT); fi
	@if [ $(NAME) = board ] || [ $(NAME) = dram ]; then $(CXX) -std=c++17 -O2 -ffp-contract=off board/cube.cpp -o $(OBJ)/cube && $(OBJ)/cube --print 3 > $(OUT)/writes.txt; fi
ifeq ($(SIM),icarus)
	iverilog -g2012 -Wall -Wno-timescale -y rtl -y dram -Y .sv $(if $(GPU_NUMBER),-P$(TOP).VERSION=$(GPU_NUMBER)) -s $(TOP) -o $(OBJ)/sim.vvp $(PKGS) tb/$(TOP).sv
	@cd $(OUT) && vvp -n ../obj/$(NAME)/sim.vvp -fst
else
	verilator --binary --quiet -j 0 --trace-fst $(LZ4) --timescale 1ns/1ps -Wno-WIDTHEXPAND $(NEVER_SET) -y rtl -y dram $(if $(GPU_NUMBER),-GVERSION=$(GPU_NUMBER)) --top-module $(TOP) --Mdir $(OBJ) -o sim $(PKGS) tb/$(TOP).sv
	@cd $(OUT) && ../obj/$(NAME)/sim $(RANDOM_START) +verilator+quiet
endif
	@if [ -z "$(VIDEO)" ] && ls $(OUT)/frame_*.hex >/dev/null 2>&1; then .venv/bin/python scripts/to_image.py $(OUT); fi
	@if [ -f scripts/check_$(NAME).py ]; then .venv/bin/python scripts/check_$(NAME).py $(OUT); fi
	@if [ -n "$(VIDEO)" ]; then .venv/bin/python $(TO_VIDEO) $(OUT); fi

check-tb:
	@test -f tb/$(TOP).sv || { echo "There is no tb/$(TOP).sv. TB is the name of a testbench, for example: make run TB=tile_gpu2"; exit 1; }

# Vivado runs in Docker and can only see this folder, so it works on a copy of rtl/, board/ and dram/.
# Docker remembers how files looked before. Listing the folder makes it look again, or Vivado could build
# an old version.
VIVADO := $(HOME)/vivado-mac
GPU    ?= tile_gpu2

fpga:
	@mkdir -p $(VIVADO)/work/triangle-gpu
	@rsync -a --delete rtl board dram $(VIVADO)/work/triangle-gpu/
	@docker start vivado > /dev/null 2>&1 && docker exec vivado ls -lR /work/triangle-gpu > /dev/null || true
	@rm -f $(VIVADO)/work/triangle-gpu/gpu.bin
	$(VIVADO)/vivado triangle-gpu/$(if $(filter %_dram,$(GPU)),dram,board)/build.tcl $(GPU)
	@cp $(VIVADO)/work/triangle-gpu/gpu.bin board/$(GPU).bin
	@grep "^BUILD_OK" $(VIVADO)/work/vivado.log
	@echo "Now copy board/$(GPU).bin to the gpu folder on the board's card."

lint:
	@for f in $(filter-out $(PKGS),$(wildcard rtl/*.sv)); do \
	  echo "Checking $$f"; verilator --lint-only -Wall -Wno-fatal -y rtl $(PKGS) $$f || exit 1; done

clean:
	rm -rf build
