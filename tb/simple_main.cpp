#include <verilated.h>
#include <verilated_vcd_c.h>
#include "Vsimple_tb.h"

int main(int argc, char** argv) {
    VerilatedContext* contextp = new VerilatedContext;
    contextp->commandArgs(argc, argv);
    contextp->traceEverOn(true);
    
    Vsimple_tb* top = new Vsimple_tb{contextp};
    
    VerilatedVcdC* tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("simple.vcd");
    
    while (!contextp->gotFinish()) {
        top->eval();
        tfp->dump(contextp->time());
        contextp->timeInc(1);
    }
    
    tfp->close();
    delete top;
    delete tfp;
    delete contextp;
    
    return 0;
}
