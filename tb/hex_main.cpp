#include <verilated.h>
#include <verilated_vcd_c.h>
#include "Vhex_tb.h"

int main(int argc, char** argv) {
    VerilatedContext* contextp = new VerilatedContext;
    contextp->commandArgs(argc, argv);
    contextp->traceEverOn(true);
    
    Vhex_tb* top = new Vhex_tb{contextp};
    
    VerilatedVcdC* tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("hex_tb.vcd");
    
    while (!contextp->gotFinish()) {
        top->eval();
        tfp->dump(contextp->time());
        contextp->timeInc(1);
    }
    
    // Check test result
    bool passed = top->test_passed;
    
    tfp->close();
    delete top;
    delete tfp;
    delete contextp;
    
    return passed ? 0 : 1;
}
