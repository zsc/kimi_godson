# Godson-2 OoO Core Makefile

# Verilator configuration
VERILATOR = verilator
VERILATOR_FLAGS = -Wall -Wno-fatal -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND --trace --timing --binary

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
	rm -rf obj_dir sim.vvp godson2_tb.vcd

# Help
help:
	@echo "Godson-2 OoO Core Makefile"
	@echo ""
	@echo "Targets:"
	@echo "  all          - Build and run simulation (default)"
	@echo "  sim          - Run simulation with Icarus Verilog"
	@echo "  sim-verilator - Run simulation with Verilator"
	@echo "  sim-icarus   - Run simulation with Icarus Verilog"
	@echo "  wave         - View waveforms with GTKWave"
	@echo "  lint         - Run linter (Verilator)"
	@echo "  clean        - Remove build artifacts"
	@echo "  help         - Show this help"
