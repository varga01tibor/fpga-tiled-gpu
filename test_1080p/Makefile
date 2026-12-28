# Everything for the 1080p test. Type these in the folder test_1080p:
#   make run     simulate it, check what the pretend monitor saw, and save the pictures in build/
#   make lint    picky check of every module
#   make fpga    build ../board/test_1080p.bin for the PYNQ-Z1 (Vivado needs about 6 minutes). This is for my
#                Mac, where Vivado runs in Docker. For any other Vivado, the command is at the top of build.tcl.

OUT    ?= build
VIVADO := $(HOME)/vivado-mac
COPY   := $(VIVADO)/work/test_1080p

# start every unset register with random bits, so that a forgotten reset can't hide behind a lucky zero
RANDOM_START := +verilator+rand+reset+2 +verilator+seed+1

.PHONY: run lint fpga

run:
	@mkdir -p $(OUT)
	verilator --binary --timing --quiet -j 0 -O3 --timescale 1ns/1ps -Wno-WIDTHEXPAND -Wwarn-UNDRIVEN \
	  -y . -y ../rtl --top-module tb_test_1080p --Mdir $(OUT)/obj -o sim tb_test_1080p.sv
	cd $(OUT) && obj/sim $(RANDOM_START) +verilator+quiet
	../.venv/bin/python check_test_1080p.py $(OUT)

lint:
	@for m in font test_picture hdmi_1080p test_1080p; do \
	  echo "Checking $$m.sv"; verilator --lint-only -Wall --quiet -y . -y ../rtl $$m.sv || exit 1; done

# Vivado runs in Docker and can only see its own folder, so it works on a copy.
# If the build fails, make stops there and doesn't touch ../board/test_1080p.bin.
# "docker start" does nothing if the container is already running, so other builds in it go on.
fpga:
	@docker info > /dev/null 2>&1 || { open -g -a Docker; until docker info > /dev/null 2>&1; do sleep 2; done; }
	@docker start vivado > /dev/null
	@mkdir -p $(COPY)/rtl $(COPY)/board $(COPY)/test_1080p
	@cp ../rtl/tmds_encoder.sv $(COPY)/rtl/
	@cp ../board/serialiser.sv ../board/arm_settings.tcl $(COPY)/board/
	@cp font.sv test_picture.sv hdmi_1080p.sv test_1080p.sv clocks_1080p.sv top_1080p.sv pins.xdc build.tcl $(COPY)/test_1080p/
# The container remembers how long each file was before the copy. Listing them makes it look again, or Vivado could see old versions.
	@docker exec vivado ls -lR /work/test_1080p/rtl /work/test_1080p/board /work/test_1080p/test_1080p > /dev/null
	docker exec vivado bash -c 'source $$(ls /opt/Xilinx/*/Vivado/settings64.sh | head -1); cd /work/test_1080p; exec vivado -mode batch -nojournal -log /work/test_1080p/vivado.log -source test_1080p/build.tcl'
	@cp $(COPY)/test_1080p.bin ../board/test_1080p.bin
	@grep "^BUILD_OK" $(COPY)/vivado.log
	@echo "Now copy board/test_1080p.bin to the gpu folder on the board's card, and there start it with \"bash /boot/gpu/start.sh 1080p\"."
