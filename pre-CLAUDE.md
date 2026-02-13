组保留站
定点、浮点
保留站后读操作数
物理寄存器堆

In fetch stage, the ICACHE and ITLB is read according to the content of PC. Four new instructions are sent to IR if the instruction fetch is TLB hit and cache hit. 
In pre-decode stage, branch instructions are found and their directions are predicted.
In decode stage, four instructions in IR are decoded into internal format of Godson-2.
In register rename stage, a new physical register is allocated for each logical destination register, and the logical source register is renamed to the latest physical register allocated for the same logical register. Inter-instruction dependencies among four instructions mapped in the same cycle are also checked. 
In dispatch stage, the renamed instructions are dispatched to the fix- or floating-point reservation station for being executed, and are sent to the reorder queue for in-order graduation. Associated instructions are also sent to branch queue and memory queue. 
In issue stage, one instruction with all required operands ready is selected from the fix- or floating-point reservation station for each functional unit. Each instruction with unready source operands snoops result and forward buses for their operands. 
In register read stage, the issued instruction reads its source operands from the physical register file and is sent to the associated functional units. 
In execution stage, the instruction is executed. The calculation result is written back to the register file. Result buses are also sent to the reservation station for snooping and to the register mapping table to notify that the associated physical register is ready.  
In commit stage, up to four instructions can be committed in program order per cycle. Committed instructions are sent to the register mapping module to confirm the mapping of its destination register and release the old one. They are also sent to the memory access queue to allow committed store instructions to write cache or memory. 

功能
把逻辑寄存器号转化为物理寄存器号
消除WAR和WAW相关，建立RAW相关关系。
使用CAM寄存器重命名表，每项包括如下内容
State：四个状态MAP_EMPTY、MAP_MAPPED、MAP_WRITEBACK、MAP_COMMIT。
Name：该物理寄存器对应的逻辑寄存器号。
valid：在多个物理寄存器对应一个逻辑寄存器时用该位表示哪个是最近被映射的。
brqid：表示该操作的基本块号，即相应操作后面的转移操作所在的转移队列号，用于转移猜错时取消重命名。
其他。
操作
重命名：为目标寄存器分配一个空闲的重命名寄存器（状态置为MAPPED），为源寄存器根据依赖关系找到相应的重命名或结构寄存器号。
执行：把重命名寄存器的状态置为WTBK 。
提交：把目标寄存器的值变成软件可见（把重命名寄存器的状态置为COMMIT），释放原来的重命名寄存器（状态置为EMPTY）。
转移猜错或例外：取消后面的已经建立的重命名关系

定点和浮点队列分开，相当于分组保留站
操作寄存器重命名后进入发射队列，取指和译码过程中发生例外的操作不进入发射队列
发射队列内容
fu: 3位，执行该操作的功能部件号，全1表示空。
roqid: 6位，Reorder队列索引。
cp0qid: CP0队列索引。
brqid: 转移队列索引，也是一个操作的基本块号。
op: 8位，操作码。
pdest: 7位，物理目标寄存器号。
psrc1: 7位，第一个物理源寄存器号。
prdy1: 1位，第一个源寄存器准备好标志。
psrc2: 7位，第二个物理源寄存器号。
prdy2: 1位，第二个源寄存器准备好标志。

发射队列内容
cp0src: 用于保证在一个操作完成后它后面的操作才能发射。定点队列独有。
cp0rdy: 用于保证在一个操作完成后它后面的操作才能发射。定点队列独有。
crdy: 用于保证一个操作发射前它前面的所有操作都已经完成。定点队列独有。
taken: 转移猜测结果，为1表示猜测跳转。
imm: 定点队列为16位立即数。
fmt: 定点队列用fmt表示乘除的辅助操作码，浮点队列时为5位fmt。
age: 表示一个操作在操作队列中等待时间的长短。
next_issue_d: 表示每个功能部件下一拍准备发射的操作。

乱序发射
对于每个功能部件每次在已经准备好可以发射的操作中找最早进入队列的进行发射。
发射队列中增加age域。
数据准备好的判断：（1）寄存器重命名阶段根据物理寄存器状态表判断该物理寄存器是否可用；（2）操作队列侦听有关有关功能部件的写回结果，把等待该结果的操作数置为有效；（3）发射时，也侦听功能部件的结果。
Forwarding机制的实现
在发射过程中检查有关操作是否准备好时考虑三种情况，一是当前操作队列中的准备好位，二是当前正在写回的目标寄存器号跟操作队列中每一个源寄存器号的比较，三是下一拍写回的目标寄存器号跟操作队列中每一个源寄存器号的比较。

特殊操作的次序控制
操作发射一般是无序的，但有些特殊操作需要特殊控制。
WAIT_ISSUE_OP操作，该操作必须等它前面的操作都完成后才能发射，如MFC0操作必须等它前面的所有操作都完成后才能保证读出的控制寄存器值是正确的。
STALL_ISSUE_OP操作，该操作后面的操作必须等该操作完成后才能发射，如TLBW操作后的访存操作要用到TLBW操作所写的内容，而且这些内容没有进行寄存器重命名。
STALL_FETCH_OP操作，这些操作要求在该操作完成之前停止取指，这些操作包括TLBR、MTC0、ERET（EntryHi，Status，Config）等。实现时并不真正停止取指，而是通过一种特殊的停止取指例外（EX_STALLF）取消该操作的后续操作。

所有操作在重命名后到Commit之前一直在ROQ中
ROQ保证所有操作有序结束
寄存器重命名后有序进入、乱序执行、有序结束
ROQ还保存部分执行结果
如evzoui、例外、JR等
ROQ的内容
state: ROQ_EMPTY、ROQ_MAPPED、ROQ_BRWTBK和ROQ_WRITEBACK。
op: 8位，操作码。
pdest_old: 7位，dest原来对应的物理寄存器
pdest: 7位，物理目标地址寄存器。
cp0qid: 
brqid: 

ROQ的内容
evzoui: 6位，浮点操作的EVZOUI结果写到此域。
ex: 1位，表示是否发生例外。
excode: 6位，例外原因。
brerr: 表示转移猜测错误。
taken: 表示转移成功。
c: 1位，用于保存浮点比较结果。
bd: 1 位，表示是否为延迟槽操作。
ce: 发生协处理器不可用例外时给出协处理器号。
pc: 64位，该操作对应的PC值，对于转移操作，保存未猜测转移路径的地址，对于JR和JALR操作，保存转移目标地址。

重命名
每次按序把重命名后的操作送入Reorder队列
写回
根据结果总线的roqid号把ROQ的状态改为ROQ_WRITEBACK，转移操作置为ROQ_BRWTBK
执行过程中的例外写回ex和excode，浮点操作写回evzoui，JR和JALR写回PC。
Commit
每次按序commit四个已经写回的操作，例外操作不commit。
形成例外总线
例外操作必须成为ROQ第一个操作才能形成例外总线。

转移队列内容
每拍只能译码一条转移指令
valid：有效位
index：表示相应转移指令在BHT表中的位置
status：PHT的状态计数器
target：转移目标地址
ghr：全局历史寄存器
形成转移总线
在ROQ中找到第一个ROQ_BRWTBK项形成转移总线brbus，并置为ROQ_WRITEBACK状态
形成brmask位送到各模块，各模块根据brmask决定是否取消
读取BRQ内容送到取指部分

---
实现一个可测的 cpu
将以上变成 gemini-cli/codex 能用的 SPEC markdown。
