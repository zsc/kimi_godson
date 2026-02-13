# Godson-2 OoO Core Makefile

# Verilator configuration
VERILATOR = verilator
VERILATOR_FLAGS = -Wall -Wno-fatal -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND --trace --timing --binary

# Compiler configuration
COMPILER_DIR = compiler
GODSONCC = dune exec --root $(COMPILER_DIR) bin/godsoncc.exe --

# Icarus Verilog configuration (alternative)
IVERILOG = iverilog
VVP = vvp

# Source files
RTL_DIR = rtl
TB_DIR = tb
INC_DIR = include

SRCS = $(RTL_DIR)/cam_map_table.sv \
       $(RTL_DIR)/roq.sv \
       $(RTL_DIR)/brq.sv \
       $(RTL_DIR)/issue_queue.sv \
       $(RTL_DIR)/physical_regfile.sv \
       $(RTL_DIR)/alu.sv \
       $(RTL_DIR)/agu.sv \
       $(RTL_DIR)/fetch_decode.sv \
       $(RTL_DIR)/godson2_core.sv

TB_SRC = $(TB_DIR)/godson2_tb.sv

# Default target
.PHONY: all clean sim wave lint

all: sim

# Verilator build
obj_dir/Vgodson2_tb: $(SRCS) $(TB_SRC)
	$(VERILATOR) $(VERILATOR_FLAGS) -I$(INC_DIR) --top-module godson2_tb $(TB_SRC) $(SRCS)

# Run simulation with Verilator
sim-verilator: obj_dir/Vgodson2_tb
	./obj_dir/Vgodson2_tb

# Icarus Verilog build
sim.vvp: $(SRCS) $(TB_SRC)
	$(IVERILOG) -g2012 -I$(INC_DIR) -o $@ $(SRCS) $(TB_SRC)

# Run simulation with Icarus
sim-icarus: sim.vvp
	$(VVP) -n sim.vvp

# Run simulation (default to Verilator; Icarus has limited SV support)
sim: sim-verilator

# View waveforms
wave: godson2_tb.vcd
	gtkwave godson2_tb.vcd &

# Lint only
lint:
	$(VERILATOR) --lint-only -I$(INC_DIR) $(SRCS)

# Clean build artifacts
clean:
	rm -rf obj_dir sim.vvp godson2_tb.vcd hex_tb.vcd
	rm -f compiler/factorial.hex compiler/fibonacci.hex compiler/mandelbrot.hex
	rm -f compiler/simple.hex

# Compiler targets
compiler-build:
	cd $(COMPILER_DIR) && dune build

factorial.hex: compiler/examples/factorial.c compiler-build
	$(GODSONCC) $< -o $@

fibonacci.hex: compiler/examples/fibonacci.c compiler-build
	$(GODSONCC) $< -o $@

mandelbrot.hex: compiler/examples/mandelbrot.c compiler-build
	$(GODSONCC) $< -o $@

# Hex loader testbench
obj_dir/Vhex_tb: $(SRCS) $(TB_DIR)/hex_tb.sv $(TB_DIR)/hex_main.cpp
	$(VERILATOR) $(VERILATOR_FLAGS) -I$(INC_DIR) --top-module hex_tb \
		-CFLAGS "-DTB_HEX_LOADER" \
		$(TB_DIR)/hex_tb.sv $(SRCS) --exe $(TB_DIR)/hex_main.cpp

# End-to-end tests
TEST_HEX_FILE ?= factorial.hex
TEST_EXPECT ?= 3628800

run-hex: obj_dir/Vhex_tb $(TEST_HEX_FILE)
	./obj_dir/Vhex_tb +imem=$(TEST_HEX_FILE) +expect=$(TEST_EXPECT)

test-factorial: factorial.hex obj_dir/Vhex_tb
	./obj_dir/Vhex_tb +imem=factorial.hex +expect=3628800

test-fibonacci: fibonacci.hex obj_dir/Vhex_tb
	./obj_dir/Vhex_tb +imem=fibonacci.hex +expect=55

test-mandelbrot: mandelbrot.hex obj_dir/Vhex_tb
	./obj_dir/Vhex_tb +imem=mandelbrot.hex +expect=2480

test-e2e: test-factorial test-fibonacci test-mandelbrot
	@echo "=== All end-to-end tests passed! ==="

# Help
help:
	@echo "Godson-2 OoO Core Makefile"
	@echo ""
	@echo "Core Simulation Targets:"
	@echo "  all          - Build and run simulation (default)"
	@echo "  sim          - Run simulation (Verilator)"
	@echo "  sim-verilator - Run simulation with Verilator"
	@echo "  sim-icarus   - Run simulation with Icarus Verilog"
	@echo "  wave         - View waveforms with GTKWave"
	@echo "  lint         - Run linter (Verilator)"
	@echo ""
	@echo "Compiler Targets:"
	@echo "  compiler-build - Build the OCaml C compiler"
	@echo "  factorial.hex  - Compile factorial example"
	@echo "  fibonacci.hex  - Compile fibonacci example"
	@echo "  mandelbrot.hex - Compile mandelbrot example"
	@echo ""
	@echo "End-to-End Test Targets:"
	@echo "  obj_dir/Vhex_tb - Build hex loader testbench"
	@echo "  run-hex        - Run with custom hex file (TEST_HEX_FILE=xxx TEST_EXPECT=yyy)"
	@echo "  test-factorial - Run factorial test"
	@echo "  test-fibonacci - Run fibonacci test"
	@echo "  test-mandelbrot- Run mandelbrot test"
	@echo "  test-e2e       - Run all end-to-end tests"
	@echo ""
	@echo "Utility Targets:"
	@echo "  clean        - Remove build artifacts"
	@echo "  help         - Show this help"
