# SPEC：Godson-2 风格 4 发射乱序核（可测实现版）

> 目标：把你给出的 Godson-2 相关描述（取指/译码/重命名/发射/执行/写回/提交、CAM 重命名表、定点/浮点分组保留站、ROQ/BRQ、转移恢复、Forwarding、特殊指令次序控制等）整理成 **gemini-cli / codex 能直接据此实现** 的工程级 SPEC。  
> 本 SPEC 以“**可实现 + 可验证**”为第一优先；复杂部件（ICache/DTLB/CP0/TLB）允许先用 *Always-hit/单周期* stub，保证流水与乱序机制可测。

---

## 0. 范围与非目标

### 0.1 范围（本 SPEC 必须实现）
- 单核、顺序 ISA 语义正确的乱序执行核心：
  - 4-wide：Fetch/Decode/Rename/Dispatch 每拍最多 4 条
  - Commit：每拍最多 4 条按程序顺序提交
- 关键结构：
  - **CAM 重命名表（物理寄存器表）**：消除 WAR/WAW，建立 RAW
  - **分组保留站 / 发射队列**：定点队列 + 浮点队列
  - **ROQ（Reorder Queue）**：有序结束；保存异常/分支/部分结果
  - **BRQ（Branch Queue）**：分支预测/恢复相关信息（每拍最多译码 1 条分支）
  -（可选但建议）Memory Queue / LSQ：至少要支持“Store commit 后写内存”
- Forwarding/旁路：发射判定与寄存器读阶段均要侦听写回结果（含 next-cycle 预告）
- 分支猜错/异常恢复：取消后续已建立的重命名关系、ROQ/IQ/Fetch 路径清空重定向

### 0.2 非目标（可后续扩展）
- 完整 Godson-2 的缓存/多级 TLB/AXI 队列细节（ucqueue/wtbkqueue/missqueue）
- 完整 MIPS/Loongson 全指令集与 CP0/TLB 精确行为  
  > **但**：为了可测，必须至少提供“非法指令/异常/分支重定向/提交 trace”机制。

---

## 1. 参数与约定

### 1.1 全局参数（建议默认值，可参数化）
- `XLEN = 64`（数据位宽）
- `ILEN = 32`（指令位宽）
- `FETCH_W = 4`（每拍取/译码/重命名/派发最大条数）
- `COMMIT_W = 4`（每拍提交最大条数）
- `ROQ_SIZE = 64`（`roqid` 6bit）
- `BRQ_SIZE = 16`（`brqid` 4bit，建议；也可 32）
- `INT_PRF_SIZE = 128`（`pdest/psrc` 7bit）
- `FP_PRF_SIZE  = 128`（`pdest/psrc` 7bit）
- `IQ_INT_SIZE = 32`（定点发射队列条目数，建议）
- `IQ_FP_SIZE  = 32`（浮点发射队列条目数，建议）
- `CP0Q_SIZE = 16`（可选）

> 说明：你提供的字段宽度里 `pdest/psrc=7bit`，因此物理寄存器规模按 128 设计最一致。

### 1.2 功能部件（Functional Units）
- 定点：
  - `ALU1`：1-cycle
  - `ALU2`：1-cycle
  - `AGU` ：地址生成 + 访存发起（可把 load 数据返回也算写回）
- 浮点：
  - `FPU1`、`FPU2`：可先 1-cycle（stub），后续扩展多周期
- `fu` 编码：3bit  
  - `000 ALU1`
  - `001 ALU2`
  - `010 AGU`
  - `011 FPU1`
  - `100 FPU2`
  - `111` 表示 IQ entry 空（与原描述一致：fu 全 1 表示空）

### 1.3 术语
- **逻辑寄存器（architectural / logical）**：ISA 可见的寄存器号
- **物理寄存器（physical）**：重命名后真正存放数据的寄存器
- **RAW/WAR/WAW**：数据相关
- **ROQ**：所有指令从 Rename 到 Commit 一直存在
- **BRQ**：分支队列（每拍最多译码 1 条分支入队）
- **brmask**：分支恢复掩码，用于各模块决定是否取消条目

---

## 2. ISA / 微操作（uop）边界

为保证可测性，本 SPEC 不强制完整 ISA；但必须定义“内部统一 uop 格式”，并提供参考模型对齐提交结果。

### 2.1 最小可测指令子集（建议）
- 整数算术/逻辑：`ADD, SUB, AND, OR, XOR`
- 立即数：`ADDI`
- 访存：`LD, SD`（或 `LW, SW`，但建议 64 位一致）
- 分支：`BEQ, BNE`
- 跳转：`JAL, JR`（可选）
- 系统：`NOP, HALT`（测试用终止指令）
- 异常类（至少）：`ILLEGAL`（非法指令异常）

> 若要贴近原文 CP0/TLB：可以把 `MFC0/MTC0/TLBW/TLBR/ERET` 先作为“序列化特殊指令”stub，实现次序控制但不实现完整 CP0。

### 2.2 内部 uop（必须字段）
每条进入 Rename/ROQ/IQ 的 uop 至少包含：
- `pc[63:0]`
- `op[7:0]`（内部操作码）
- `fu[2:0]`
- `is_branch, is_load, is_store, is_fp, writes_rd`
- 逻辑寄存器号：
  - `ldest`（可选：5bit 或更多）
  - `lsrc1, lsrc2`
- 立即数/格式：
  - `imm`（定点 16bit 起步即可）
  - `fmt`（浮点 5bit，可选）
- 重命名后字段：
  - `pdest[6:0]`
  - `psrc1[6:0]`, `prdy1`
  - `psrc2[6:0]`, `prdy2`
- 队列索引：
  - `roqid[5:0]`
  - `brqid[BRQ_W-1:0]`
  - `cp0qid`（可选）

---

## 3. 流水线阶段（必须遵循的架构行为）

### 3.1 阶段列表（与你提供的文字一致）
1. **Fetch**：用 PC 读 `ITLB + ICache`（可 stub always hit）；成功则把 4 条指令送 IR
2. **Pre-decode**：识别分支并预测方向
3. **Decode**：把 IR 中最多 4 条译码为内部格式
4. **Rename**：为每个逻辑目标寄存器分配新物理寄存器；源寄存器映射到最新物理寄存器；同拍 4 条内部相关检查
5. **Dispatch**：送入定点/浮点发射队列（组保留站），并送入 ROQ；相关指令同时送 BRQ/MemQ/CP0Q
6. **Issue**：每个 FU 从对应队列中挑 1 条“操作数都 ready”的指令（优先最老）
7. **RegRead**：从物理寄存器堆读取源操作数（并做旁路）
8. **Execute**：执行；产生写回结果
9. **Writeback**：写回 PRF；广播到队列与重命名表
10. **Commit**：按程序顺序每拍最多提交 4 条；提交时确认映射并释放旧物理寄存器；提交 store 后允许写内存

### 3.2 全局时序约束
- Rename/Dispatch/ROQ 入队必须按程序顺序
- 执行与写回可乱序
- Commit 必须严格按 ROQ 顺序（head→tail）

---

## 4. 关键结构与状态机（核心）

## 4.1 CAM 重命名表（Register Map / Physical Register State Table）

### 4.1.1 表项定义（每个物理寄存器 1 项）
每项至少包含（来自原文）：
- `State`：`MAP_EMPTY / MAP_MAPPED / MAP_WRITEBACK / MAP_COMMIT`
- `Name`：该物理寄存器对应的逻辑寄存器号（例如 5bit）
- `valid`：若多个物理寄存器对应同一逻辑寄存器，此位表示“最新映射”
- `brqid`：该映射建立时所属基本块号（用于猜错/例外取消重命名）
-（可选）`is_fp`：区分 INT/FP 两套表（也可以用两张表）

### 4.1.2 Reset 规则（必须确定，便于可测）
- 对 INT：
  - 逻辑寄存器 `r0..r31` 初始映射到物理 `p0..p31`
  - 这些 `p0..p31`：`State=MAP_COMMIT, valid=1, Name=对应逻辑号`
  - `p32..p127`：`State=MAP_EMPTY`
- 对 FP：同理（`f0..f31` -> `pf0..pf31`）
- free-list 初始化包含所有 `MAP_EMPTY` 的物理寄存器

### 4.1.3 操作语义（必须完全遵守原文）
- **重命名（Rename）**
  1. 若指令写目标寄存器：
     - 从 free-list 分配一个空闲物理寄存器 `pnew`
     - `pnew.State = MAP_MAPPED`
     - `pnew.Name = ldest`
     - `pnew.valid = 1`
     - `pnew.brqid = 当前指令 brqid`
     - 找到当前 `ldest` 的“最新映射”物理寄存器 `pold`（CAM: `Name==ldest && valid==1`）
       - 将 `pold.valid = 0`
       - 将 `pold` 记录进该指令的 `pdest_old` 并写入 ROQ（见 4.3）
  2. 对源寄存器：
     - `psrc = CAM(Name==lsrc && valid==1)`
     - `prdy = (psrc.State==MAP_WRITEBACK || psrc.State==MAP_COMMIT)`
  3. **同拍 4 条依赖检查（必须）**：同拍内后面的指令若读到前面指令写的逻辑寄存器，必须读到前面分配的 `pnew`。  
     建议实现：按程序顺序在 Rename 中用一个临时 `temp_map[logical]` 顺序处理 0..(N-1) 条。

- **执行完成（Writeback）**
  - 将该 `pdest.State = MAP_WRITEBACK`
  - 广播写回总线，供队列侦听把等待该 `pdest` 的源操作数置 ready

- **提交（Commit）**
  - 将该 `pdest.State = MAP_COMMIT`
  - 释放 `pdest_old`：
    - `pdest_old.State = MAP_EMPTY`
    - `pdest_old.valid = 0`
    - 回收至 free-list

- **转移猜错或例外（Flush/Recover）**
  - 取消后面的已建立重命名关系：对 map 表中 `brqid` 命中 `brmask` 的条目，回滚为 `MAP_EMPTY` 并回收物理寄存器
  - 回滚后必须恢复每个逻辑寄存器的“最新映射 valid=1”：
    - 最简单可测实现：进入 recovery 模式，暂停前端 N 拍，扫描 map 表，对每个逻辑寄存器挑选一个 remaining entry 置 valid=1（优先最新建立的；可用“物理寄存器号越大越新”或“额外 seq”字段辅助）
    - 若实现更强：维护 `temp_map`/RRAT（可选），但必须保证 flush 后 rename 查到的是正确映射

### 4.1.4 例子（必须用于单测）
原文示例链：
```text
add r01,r01,r01
add r01,r01,r01
add r01,r01,r01
add r01,r01,r01
````

重命名后（示意）：

```text
add pr32, pr01, pr01
add pr33, pr32, pr32
add pr34, pr33, pr33
add pr35, pr34, pr34
```

单测要求：四条在同拍 rename 时必须正确形成 RAW 链（后者源=前者 dest）。

---

## 4.2 发射队列（Issue Queue / Reservation Station）——分组保留站

### 4.2.1 队列划分

* 定点队列 `FixQueue`（Integer IQ）
* 浮点队列 `FloatQueue`（FP IQ）

> 原文：“定点和浮点队列分开，相当于分组保留站；寄存器重命名后进入发射队列；取指和译码过程中发生例外的操作不进入发射队列。”

### 4.2.2 IQ Entry 字段（必须至少包含原文字段）

通用字段：

* `fu[2:0]`：功能部件号；`3'b111` 表示空
* `roqid[5:0]`
* `cp0qid[...]`（可选）
* `brqid[BRQ_W-1:0]`
* `op[7:0]`
* `pdest[6:0]`
* `psrc1[6:0]`, `prdy1`
* `psrc2[6:0]`, `prdy2`
* `taken`：分支预测结果（分支 uop 可用）
* `age[...]`：等待时间/年龄（用于 oldest-first）

定点队列额外字段（原文“定点队列独有”）：

* `cp0src`：序列化依赖源（见 7.1）
* `cp0rdy`：序列化依赖是否满足
* `crdy`：保证发射前“前面所有操作已完成”（WAIT_ISSUE_OP）
* `imm[15:0]`
* `fmt`：乘除辅助操作码（若实现 mul/div）

浮点队列额外字段：

* `fmt[4:0]`：浮点格式/子操作码

### 4.2.3 Dispatch 规则

* rename 后的 uop：

  * 若 `is_fp=0` → `FixQueue`
  * 若 `is_fp=1` → `FloatQueue`
* dispatch 同时将 uop 入 ROQ（4.3）
* 若队列满或 ROQ 满：必须 backpressure，停住前端（保持指令不丢）

### 4.2.4 Ready 判定（必须含三路考虑，来自原文）

对每个源操作数 ready 判定要考虑三种情况：

1. IQ entry 内部 `prdy` 位
2. **当前拍正在写回** 的目标寄存器号与 `psrc` 比较（命中则视为 ready）
3. **下一拍将写回** 的目标寄存器号与 `psrc` 比较（命中则视为 ready）

> 注：实现“下一拍将写回”需要 FU pipeline 给出 `wb_next_valid/wb_next_pdest` 预告。若初版不实现多周期，可把 next-cycle 预告与 current-cycle 等价（依然保留接口，便于后续扩展）。

### 4.2.5 乱序发射策略（必须）

* “对于每个功能部件每次在已经准备好可以发射的操作中找最早进入队列的进行发射。”
* IQ entry 增加 `age` 域：

  * 每拍对非空 entry：`age = age + 1`（饱和）
  * 发射时：在所有 `ready && fu_match` 的 entry 中选 `age` 最大（最老）

---

## 4.3 ROQ（Reorder Queue）——有序结束

### 4.3.1 基本原则（必须）

* 所有操作在 rename 后到 commit 前一直在 ROQ 中
* ROQ 保证所有操作有序结束（commit in-order）
* 重命名后：有序进入、乱序执行、有序结束
* ROQ 还保存部分执行结果（原文：evzoui、例外、JR 等）

### 4.3.2 ROQ Entry 字段（按原文，允许 stub）

必须字段：

* `state`：`ROQ_EMPTY / ROQ_MAPPED / ROQ_BRWTBK / ROQ_WRITEBACK`
* `op[7:0]`
* `pdest_old[6:0]`
* `pdest[6:0]`
* `cp0qid`（可选）
* `brqid`

异常/分支相关字段（建议全做，便于可测）：

* `ex`：是否发生例外
* `excode[5:0]`
* `brerr`：转移猜测错误
* `taken`：分支实际结果
* `pc[63:0]`：该操作对应 PC；对 JR/JALR 可存目标地址等
* `bd`：是否延迟槽（若不实现 MIPS delay slot，可固定 0）
* `ce`：协处理器号（可选）
* `c`：浮点比较结果（可选）
* `evzoui[5:0]`（可选）

### 4.3.3 状态转换（必须）

* Rename/Dispatch 入 ROQ：`ROQ_EMPTY -> ROQ_MAPPED`
* 写回：

  * 普通指令：`ROQ_MAPPED -> ROQ_WRITEBACK`
  * 分支指令：`ROQ_MAPPED -> ROQ_BRWTBK`（用于形成 brbus）
* 形成 brbus 后：

  * “在 ROQ 中找到第一个 ROQ_BRWTBK 项形成 brbus，并置为 ROQ_WRITEBACK 状态”
* Commit：

  * 仅当 head 开始的连续条目满足 `ROQ_WRITEBACK && ex==0` 才可提交
  * 每拍最多提交 4 条
  * 遇到 `ex==1`：必须停止提交，形成异常总线（见 6.4）

---

## 4.4 BRQ（Branch Queue）——分支队列与恢复

### 4.4.1 BRQ Entry 字段（来自原文）

* `valid`
* `index`：该分支在 BHT/PHT 的位置（可选 stub）
* `status`：PHT 状态计数器（可选 stub）
* `target`：预测目标地址
* `ghr`：全局历史寄存器（可选）

### 4.4.2 分支译码限制（必须）

* “每拍只能译码一条转移指令”
* 若 decode 4 条里包含多条 branch：

  * 只能接受最早（程序顺序最前）的那条
  * 后续指令必须 stall/保留到下一拍再译码（保证模型简单且可测）

### 4.4.3 brqid 与基本块（实现建议：可测且与原文一致的解释）

* brqid 用作“基本块号 / 转移队列索引”，用于猜错时取消。
* 推荐实现（强一致、易恢复）：

  * 维护 `cur_brqid`：当前基本块号（直到遇到一个分支指令为止）
  * 所有非分支指令：`uop.brqid = cur_brqid`
  * 当译码到一个分支指令：

    * 该分支指令也使用 `uop.brqid = cur_brqid`
    * 将该分支信息写入 `BRQ[cur_brqid].valid=1 ...`
    * 然后 `cur_brqid = cur_brqid + 1 (mod BRQ_SIZE)` 进入下一基本块
* 分支猜错发生在分支执行/写回阶段，通过 brbus 给出 mispredict 与重定向 PC。

> 该方案能保证：
>
> * 猜错时 brmask “只取消后续基本块”，不会取消分支自身所在基本块的老指令
> * map 表/IQ/ROQ 使用 brqid 标记后续条目，恢复简单

---

## 4.5 Memory Queue（可选但推荐，至少满足 Store commit 才写内存）

最小实现要求：

* Dispatch 时为每条 `is_load/is_store` 分配一个 memq entry，至少包含：

  * `roqid`
  * `is_store`
  * `addr`
  * `wdata`
  * `size/byte_en`
  * `addr_ready/data_ready`
* 执行：

  * Load：AGU 计算地址后，从 dmem 读数据并写回到 `pdest`
  * Store：AGU 计算地址与数据就绪后，先标记 store “执行完成”，但 **直到 commit 才真正写内存**
* Commit：

  * 若 head 提交的是 store：向 memq 发出 `commit_store`，memq 才对 dmem 发起写

> 初版可强制：memop 只能按程序顺序 issue（最老 memop ready 才允许），保证可测。

---

## 5. 内部总线与关键信号（建议统一 struct）

### 5.1 写回总线（Writeback Bus）

每个 FU 输出 1 路写回（可合并仲裁）：

* `wb_valid`
* `wb_roqid`
* `wb_pdest`
* `wb_value[XLEN-1:0]`
* `wb_is_branch` + `wb_taken` + `wb_target`（分支）
* `wb_ex` + `wb_excode`（异常）
* `wb_next_valid/wb_next_pdest`（下一拍预告，可选）

### 5.2 提交总线（Commit Bus）

每拍最多 4 条：

* `cm_valid[i]`
* `cm_roqid[i]`
* `cm_op[i]`
* `cm_pdest[i]`
* `cm_value[i]`（若该指令写寄存器；用于 trace/difftest）
* `cm_is_store[i]` + `cm_store_info`（若实现）
* `cm_ex`（若 head 异常）

### 5.3 转移总线（Branch Bus, brbus）

* `brbus_valid`
* `brbus_roqid`
* `brbus_brqid`
* `brbus_mispredict`
* `brbus_correct_taken`
* `brbus_correct_target`
* `brmask[BRQ_SIZE-1:0]`：用于取消后续条目
* `redirect_pc[63:0]`

---

## 6. 各阶段行为细化（可直接写 RTL）

## 6.1 Fetch / Predecode / Decode（允许 stub）

* Fetch：

  * 输入 `pc`
  * 输出 4 条指令到 IR（若 imem ready）
* Predecode：

  * 扫描 4 条，标记是否 branch，做预测（可先静态：不跳/BTB miss）
* Decode：

  * 产出最多 4 条 uop
  * 强制：每拍最多 1 条 branch uop 进入后端（其余延后）

## 6.2 Rename（核心必须严格）

输入：最多 4 条 decode uop（程序顺序）
输出：rename 后 uop + `pdest_old` + 源 `prdy` 位

算法必须满足：

* 分配 pdest（写目标才分配）
* 查找源的最新映射（CAM Name match & valid=1）
* 同拍 intra-group rename（临时 map 逐条更新）
* 写 `pdest_old` 到 ROQ entry
* brqid 标记写入 map 表 entry

## 6.3 Dispatch

* 若 ROQ 或目标 IQ 满：必须 stall（不消耗输入）
* 成功时：

  * IQ entry 写入所有字段
  * ROQ entry state=ROQ_MAPPED
  * 分支：写入 BRQ（并准备后续预测更新接口）
  * 访存：写入 memq（若实现）

## 6.4 Issue / RegRead / Execute / Writeback

* Issue：

  * 每个 FU 选择 1 条 ready & fu_match & 未被序列化阻塞 的 entry
  * 选择 oldest（age 最大）
* RegRead：

  * 读 PRF：

    * 若命中同拍写回旁路：可直接用旁路值（实现可选，但接口要留）
* Execute：

  * 产出结果/分支决议/异常
* Writeback：

  * 写 PRF[pdest]=value
  * map[pdest].State=MAP_WRITEBACK
  * ROQ[roqid].state 更新（普通->WRITEBACK，branch->BRWTBK）
  * 广播 wb，总线被 IQ snoop 更新 `prdy`

## 6.5 Commit

* 每拍最多 commit 4 条，从 ROQ head 开始连续提交
* 提交条件：`state==ROQ_WRITEBACK && ex==0`
* 提交动作：

  * map[pdest].State=MAP_COMMIT
  * 释放 `pdest_old`：map[pdest_old].State=MAP_EMPTY，回收 free-list
  * store：通知 memq 执行写内存（commit 后才写）
* 异常：

  * “例外操作必须成为 ROQ 第一个操作才能形成例外总线。”
  * 若 ROQ head `ex==1`：

    * 停止提交
    * 输出 exception bus（`excode, pc`）
    * 触发 flush/recovery（清空后续指令、回滚重命名）

---

## 7. 特殊指令次序控制（来自原文，必须可开关）

原文三类：

1. `WAIT_ISSUE_OP`：必须等前面操作都完成后才能发射（如 MFC0）
2. `STALL_ISSUE_OP`：后面操作必须等该操作完成后才能发射（如 TLBW）
3. `STALL_FETCH_OP`：要求该操作完成前停止取指（如 TLBR、MTC0、ERET 等）

### 7.1 推荐实现（可测最小集合）

* 给 uop 增加 `issue_barrier_before`（对应 WAIT_ISSUE_OP）与 `issue_barrier_after`（对应 STALL_ISSUE_OP）与 `fetch_barrier`（对应 STALL_FETCH_OP）
* Issue 规则：

  * 若 `issue_barrier_before=1`：只有当它成为“当前最老未完成指令”（可用 ROQ 顺序判断）且所有更老已 WRITEBACK 时才允许 issue
  * 若存在一个未完成的 `issue_barrier_after` 指令 X：任何 `roqid > X.roqid` 的指令禁止 issue
* Fetch 规则：

  * 若存在未完成 `fetch_barrier` 指令：暂停 fetch/decode/rename（或按原文用 EX_STALLF squash 后续，二者任选其一；建议暂停更易测）

> 这样不依赖 cp0src/cp0rdy/crdy 的细枝末节，但语义上满足“特殊次序控制”。

---

## 8. 分支处理与恢复（必须）

### 8.1 分支执行与 brbus 形成（来自原文）

* 分支 uop 执行结束写回时：

  * ROQ entry：`ROQ_MAPPED -> ROQ_BRWTBK`
* 每拍在 ROQ 中找到**最老**的 `ROQ_BRWTBK`：

  * 形成 brbus
  * 将该 ROQ entry 置为 `ROQ_WRITEBACK`

### 8.2 brmask 生成（必须清晰且可验证）

当 `brbus_mispredict=1`：

* `brmask` 必须标记“**所有属于错误路径的后续基本块**”
* 推荐生成方式（配合 4.4.3 的 brqid 方案）：

  * 记 mispred 基本块号 `B = brbus_brqid`
  * 记当前正在使用的 `cur_brqid`（下一基本块号）
  * 将区间 `(B+1 ... cur_brqid-1)`（按环形序）对应 bit 置 1
* 各模块取消规则：

  * IQ entry / ROQ entry / map entry：若其 `brqid` 命中 `brmask` → squash
  * IR/Decode pipeline：清空
  * PC 重定向到 `brbus_correct_target`（若 taken）或 `pc+4`（若 not taken，或由 decode 保存）

### 8.3 恢复重命名（必须）

* flush 后：

  * 对 map 表中 `brqid` 命中 `brmask` 的条目：释放为 EMPTY
  * 重新建立 `valid=1` 的最新映射（可进入 recovery 扫描模式完成）
* free-list 回收必须包含所有被 squash 的物理寄存器

---

## 9. Forwarding 机制（必须）

来自原文：

* 发射时检查准备好需要考虑：

  1. IQ 内 prdy 位
  2. 当前拍写回目标寄存器号匹配 psrc
  3. 下一拍写回目标寄存器号匹配 psrc

实现要求：

* IQ snoop：

  * 当 `wb_valid && wb_pdest == entry.psrcX`：将 `entry.prdyX=1`
* Issue ready 判定：

  * `readyX = entry.prdyX || (wb_valid && wb_pdest==psrcX) || (wb_next_valid && wb_next_pdest==psrcX)`
* RegRead 旁路（可选但建议）：

  * 若 `wb_valid && wb_pdest==psrcX`：operand 直接取 wb_value

---

## 10. 顶层接口（建议，便于 testbench）

### 10.1 时钟复位

* `clk`
* `reset_n`

### 10.2 指令存储器接口（简化握手）

* `imem_req_valid`
* `imem_req_addr[63:0]`
* `imem_resp_valid`
* `imem_resp_data[FETCH_W*32-1:0]`（一次返回 4 条 32-bit 指令）
  -（可选）`imem_ready/imem_resp_ready`

> 初版可固定：`imem_resp_valid` 下一拍返回，always hit。

### 10.3 数据存储器接口（简化握手）

* `dmem_req_valid`
* `dmem_req_is_store`
* `dmem_req_addr[63:0]`
* `dmem_req_wdata[63:0]`
* `dmem_req_wstrb[7:0]`
* `dmem_resp_valid`
* `dmem_resp_rdata[63:0]`

> 初版可固定：load 1-cycle 返回；store 在 commit 时发 req。

### 10.4 可测性接口（强烈建议必须做）

* **commit trace**：每拍最多 4 条

  * `trace_valid[i]`
  * `trace_pc[i]`
  * `trace_op[i]`
  * `trace_rd_logical[i]`（可选）
  * `trace_pdest[i]`
  * `trace_wdata[i]`
  * `trace_is_store[i]` + `trace_store_addr/data`（可选）
* **halt**：遇到 `HALT` 提交后拉高，结束仿真
* **debug**（可选）：当前 PC、ROQ head/tail、free-list 可用数等

---

## 11. 验证计划（本 SPEC 的“可测”定义）

### 11.1 最小验收标准（必须全部通过）

1. **WAW/WAR 消除**：同一逻辑寄存器多次写，读必须读到最近的写（通过重命名 + IQ snoop）
2. **RAW 链正确**：如示例 add 链，后续源必须改为前一条的 pdest
3. **乱序执行但有序提交**：构造长延迟指令（可用 fake multi-cycle FPU），保证 commit 顺序严格按程序
4. **Forwarding 生效**：不写回到 PRF 也能在 issue/regread 旁路得到结果（至少 current-cycle wb 命中）
5. **分支猜错恢复**：

   * 错路径上的指令不得提交
   * flush 后 map 表恢复正确（valid 与物理寄存器回收正确）
6. **异常精确性（precise exception）**：

   * 只有当异常指令到 ROQ head 才对外报告
   * 异常后的指令不得提交
7. **store commit 才写内存**：store 执行可先计算地址，但直到 commit 才更新内存模型

### 11.2 推荐测试集（可直接写 testbench）

* **Rename 单测**

  * 连续 WAW：`r1=r1+1; r1=r1+1; ...`
  * 同拍 4 条内部依赖：`r1=...; r2=r1+...; r3=r2+...`
* **Issue oldest-first**

  * 同 FU 多条 ready，检查 age 最大者先发射
* **Forwarding**

  * 让消费者在 producer 写回同拍即可 ready
* **ROQ commit 4-wide**

  * 连续 8 条 1-cycle 指令，观察每拍 commit 4 条
* **Branch flush**

  * 构造预测错误，确保后续 brqid 命中 brmask 的条目全部 squash
* **Exception**

  * 插入 illegal 指令，确保其后不提交、且异常在 head 才报告
* **Store ordering**

  * store 后 load 同地址，确保读取到正确值（可先简化：强制 memop in-order）

### 11.3 参考模型（强烈建议）

* 写一个顺序解释器（只实现最小子集）
* 每次 commit 生成 `(pc, op, arch_rd, value, store)` 与参考模型对比
* 分支/异常时参考模型同步更新 PC

---

## 12. 实现提示（给 codex/gemini 的落地建议）

* 所有队列统一用 `valid + payload + head/tail`（ROQ/BRQ）或 “内容寻址 + 多路选择”（IQ）
* CAM 重命名表：

  * 查找 `Name==logical && valid==1` 可用全比较阵列（小规模可综合）
  * flush 后恢复 valid：建议进入 `RECOVER` 状态机，扫描表重建（简单可靠、易测）
* age：

  * entry 有效时每拍自增；发射/清空时置 0
* brmask：

  * 用环形区间生成，保证 wrap-around 正确（写单测覆盖）

---

# 附：状态枚举（建议直接复制到 RTL）

```c
// Map table
MAP_EMPTY     = 0;
MAP_MAPPED    = 1;
MAP_WRITEBACK = 2;
MAP_COMMIT    = 3;

// ROQ
ROQ_EMPTY     = 0;
ROQ_MAPPED    = 1;
ROQ_BRWTBK    = 2;
ROQ_WRITEBACK = 3;
```

---

# 附：关键伪代码（Rename / Issue / Commit）

## Rename（单拍最多 4 条，顺序处理）

```text
temp_map = speculative_map_snapshot()

for i in 0..(n-1):
  u = dec[i]
  u.psrc1 = temp_map[u.lsrc1]; u.prdy1 = is_ready(u.psrc1)
  u.psrc2 = temp_map[u.lsrc2]; u.prdy2 = is_ready(u.psrc2)

  if u.writes_rd:
    pnew = freelist.pop()
    pold = temp_map[u.ldest]
    u.pdest = pnew
    u.pdest_old = pold
    // update temp map for younger in same cycle
    temp_map[u.ldest] = pnew
    // update CAM entries
    CAM[pnew] = {State=MAPPED, Name=u.ldest, valid=1, brqid=u.brqid}
    CAM[pold].valid = 0

// after loop: enqueue uops to ROQ/IQ
```

## Issue（每 FU oldest-ready）

```text
for each FU:
  candidates = { entries | entry.valid && entry.fu==FU && entry.operands_ready && !blocked_by_barrier }
  pick entry with max(age)
  issue it
```

## Commit（最多 4 条）

```text
k=0
while k<4 and ROQ[head].state==WRITEBACK and ROQ[head].ex==0:
  e = ROQ[head]
  commit e:
    CAM[e.pdest].State = COMMIT
    free e.pdest_old -> CAM[pdest_old]=EMPTY; freelist.push(pdest_old)
    if e.is_store: memq.commit_store(e)
    trace_out(e)
  head++
  k++

if ROQ[head].ex==1:
  raise_exception(ROQ[head])
  flush_and_recover()
```

---

## 结束语：本 SPEC 的“交付物”定义

只要实现满足以下三件事，就认为达到本 SPEC：

1. 乱序执行/有序提交 + CAM 重命名（RAW 正确、WAR/WAW 消除）
2. 分支猜错/异常可恢复（不提交错路径/异常后指令）
3. 提交 trace 可与参考模型对齐（可测）

---

## 13. OCaml 编译器：C -> AST -> Godson 指令流 -> Verilator 端到端

> 目标：在本工程中新增一个 **OCaml 实现的最小 C 子集编译器** `godsoncc`，能够把 C 程序（如 `factorial.c / fibonacci.c / mandelbrot.c`）解析成 OCaml AST，并生成当前 Godson-2 风格核心可执行的 **32-bit 指令流**（`program.hex`）。  
> 同时扩展 testbench，使其能加载该指令流并用 Verilator 运行，得到可验证的程序结果（写内存 / HALT / trace）。

### 13.1 范围（本节必须实现）
- 编译器（OCaml）：
  - 输入：单文件 C（无预处理器，或仅支持极少量 `#define` 的子集，见 13.4.2）
  - 输出：`program.hex`（每行一个 32-bit 指令 word 的十六进制文本），可被 `tb` 加载
  - 必须提供：`--dump-ast`（打印/导出 AST）、`--emit-hex`（输出 hex）
- 示例程序（C）：
  - 至少提供可通过编译+仿真的 3 个示例：`factorial`、`fibonacci`、`mandelbrot`
- 端到端仿真（Verilator）：
  - testbench 支持 `+imem=<hexfile>` 加载指令
  - 支持简单数据存储器模型（always-hit/单周期）以跑通 load/store
  - 程序通过约定方式输出结果（见 13.3），仿真端检查并打印

### 13.2 非目标（允许后续扩展）
- 不追求完整 C（指针/结构体/浮点/可变参数/复杂初始化/多文件链接等）
- 不追求优化（可以先做到“能跑”）
- 不要求实现完整 libc；仅提供极小 runtime 支撑 `_start/main/exit`

### 13.3 目标 ISA：Godson-ISA-RV64-Min（建议实现以保证可编译 C）

> 说明：当前 RTL 的译码更接近 RISC-V RV64I 编码。本节定义一个“最小可测 ISA 子集”，用于编译器和 testbench 的统一目标。

#### 13.3.1 基本约定
- 指令长度：32-bit
- 寄存器：32 个整数寄存器 `x0..x31`（对应逻辑寄存器号 `0..31`）
- 端序：little-endian（数据存储器按 byte 写入；指令 word 按数值加载即可）
- `x0` 语义：**硬连线为 0**（写入被丢弃；读出恒为 0）
- 程序入口：PC reset 为 `0x0000_0000_0000_1000`（与现有 `fetch_decode` 一致）

#### 13.3.2 必须支持的指令与语义
为支持示例程序，建议最小集合为：
- 算术/逻辑：
  - `ADD rd, rs1, rs2`
  - `SUB rd, rs1, rs2`
  - `AND/OR/XOR rd, rs1, rs2`
  - `ADDI rd, rs1, imm12`（**必须正确符号扩展**）
  - `MUL rd, rs1, rs2`（用于 `mandelbrot` 的固定点乘法；可先 1-cycle stub）
- 移位立即数（固定点缩放用）：
  - `SLLI rd, rs1, shamt`
  - `SRLI rd, rs1, shamt`
  - `SRAI rd, rs1, shamt`
- 访存（always-hit stub）：
  - `LD rd, imm12(rs1)`
  - `SD rs2, imm12(rs1)`
  -（可选）`LW/SW`（若实现 word 语义）
- 控制流：
  - `BEQ rs1, rs2, imm13`
  - `BNE rs1, rs2, imm13`
  - `JAL rd, imm21`（支持 `jal x0, label` 作为无条件跳转）
- 结束指令（仿真终止）：
  - `EBREAK`：提交后 testbench 结束仿真（或触发 `trace_halt`）

> 注：若不想扩展 `MUL/shift/EBREAK/x0 语义`，则 `mandelbrot` 只能退化为极小规模/极慢软件实现；本 SPEC 推荐把这些扩展当作“工具链可测”的必要条件。

#### 13.3.3 编码（推荐沿用 RV64I/RV64M）
编译器的 assembler 必须自行编码以下格式（无需引入外部汇编器）：
- R-type：`[funct7][rs2][rs1][funct3][rd][opcode]`
  - `ADD/SUB/AND/OR/XOR/MUL` 使用该格式
- I-type：`[imm12][rs1][funct3][rd][opcode]`
  - `ADDI/LD/JALR(可选)/移位立即数` 使用该格式
- S-type：`[imm[11:5]][rs2][rs1][funct3][imm[4:0]][opcode]`
  - `SD`
- B-type：`[imm[12|10:5]][rs2][rs1][funct3][imm[4:1|11]][opcode]`
  - `BEQ/BNE`
- J-type：`[imm[20|10:1|11|19:12]][rd][opcode]`
  - `JAL`
- `EBREAK`：固定编码 `0x00100073`

### 13.4 执行环境与结果约定（使端到端可验证）

#### 13.4.1 内存映射（建议）
- `IMEM_BASE = 0x1000`：指令从这里开始放置（word 地址对齐）
- `DMEM_BASE = 0x0000`：数据存储器基址（testbench 模型）
- `STACK_TOP = 0x0800`：栈顶（程序启动时设置 `sp=x2` 为该值；可参数化）
- `RESULT_ADDR = 0x0000`：程序最终结果（64-bit）写入这里

#### 13.4.2 程序启动/结束协议
编译器必须在输出代码中插入 `_start`：
1. 初始化 `sp`：`addi x2, x0, STACK_TOP`
2. 调用/跳转到 `main`（可直接把 `main` 编译成入口并省略 call）
3. 将 `main` 的返回值（约定在 `x10`）写入 `RESULT_ADDR`：`sd x10, 0(x0)`
4. 执行 `ebreak` 终止

testbench 行为：
- 发现提交 `EBREAK` 或 `trace_halt` 后结束仿真
- 从 `RESULT_ADDR` 读取 64-bit 值并打印
- 若提供 `+expect=<u64>`，则比较一致性（不一致则 `$fatal`）

### 13.5 C 子集（MiniC64，建议足够覆盖 3 个示例）

#### 13.5.1 语法与类型
- 仅支持 64-bit 有符号整数：
  - `long` / `int64_t`（二选一，建议统一为 `long`）
- 仅支持一个入口函数：
  - `long main(void)` 或 `long main()`（无参数）
- 变量：
  - `long x;` / `long x = <expr>;`
- 语句：
  - 赋值：`x = <expr>;`
  - 块：`{ ... }`
  - 条件：`if (<expr>) <stmt> else <stmt>`（`else` 可选）
  - 循环：`while (<expr>) <stmt>`
  - 返回：`return <expr>;`
- 表达式（至少）：
  - 常量（十进制/十六进制）
  - 变量引用
  - 二元：`+ - * & | ^ << >> == !=`
  - 一元：`-`
  - 括号：`( ... )`

> 建议：为了减少比较指令需求，示例程序尽量用 “计数器递减到 0（`!= 0`）” 的循环结构，从而只依赖 `BEQ/BNE` 与 `x0==0`。

#### 13.5.2 语义约定
- `0` 为假，非 `0` 为真
- `==/!=` 结果必须规范化为 `0/1`
- `<< >>` 的移位量限制为常量（便于先实现 `SLLI/SRLI/SRAI`）

### 13.6 编译器结构（可直接实现的工程拆分）

#### 13.6.1 目录与构建（建议）
- `compiler/`：dune 工程
  - `bin/godsoncc.ml`：CLI
  - `lib/lexer.ml`：词法（ocamllex 或手写）
  - `lib/parser.mly`：语法（menhir）
  - `lib/ast.ml`：AST 定义
  - `lib/sema.ml`：语义检查（类型/作用域）
  - `lib/codegen.ml`：AST -> 线性汇编（含 label）
  - `lib/encode_rv64.ml`：汇编 -> 32-bit word 编码
  - `lib/emitter.ml`：输出 `.hex`，并可输出 `--dump-ast/--dump-asm`

CLI 约定：
```text
godsoncc <input.c> -o <program.hex>
  [--dump-ast] [--dump-asm] [--dump-hex]
  [--stack-top <hex>] [--result-addr <hex>]
```

#### 13.6.2 AST（必须具备的最小节点）
建议 AST（伪代码）：
```ocaml
type binop = Add | Sub | Mul | And | Or | Xor | Shl | Shr | Eq | Ne
type expr =
  | EInt of int64
  | EVar of string
  | EBin of binop * expr * expr
  | ENeg of expr

type stmt =
  | SDecl of string * expr option
  | SAssign of string * expr
  | SIf of expr * stmt * stmt option
  | SWhile of expr * stmt
  | SBlock of stmt list
  | SReturn of expr

type program = { main : stmt list }
```

#### 13.6.3 Codegen（约束，保证可测）
- 采用“栈上分配局部变量”的策略：
  - 为每个局部变量分配 8-byte slot（`sd/ld`）
  - `sp` 固定不变（或函数序言一次性调整），避免复杂栈指针回收
- 表达式求值：
  - 约定少量临时寄存器（如 `x10..x17`）做表达式计算
  - 寄存器不足时允许把中间值 spill 到栈上临时槽
- 逻辑真值：
  - `Eq/Ne` 生成 `0/1`（例如用 `sub` 得到差，再通过分支设置 `0/1`）
- 生成的控制流只依赖 `BEQ/BNE/JAL`：
  - `while (cond)`：生成 `L_test / L_body / L_exit`，用 `beq cond_reg, x0, L_exit` 控制

### 13.7 指令流格式（program.hex）
- 文本文件，每行一个 32-bit 十六进制 word（建议 8 hex digits，不带 `0x`）
- 第 0 行对应 `IMEM_BASE` 地址的指令 word
- testbench 按 `pc` 从数组中取 4 条指令打包返回（`inst0` 低 32 位）

### 13.8 端到端验收标准（必须全部通过）
1. `compiler` 能编译 `factorial.c` 并在仿真中得到正确结果（`RESULT_ADDR`）
2. `compiler` 能编译 `fibonacci.c` 并在仿真中得到正确结果
3. `compiler` 能编译 `mandelbrot.c` 并在仿真中得到确定性结果（建议为 checksum）
4. `--dump-ast` 输出与输入 C 一致的 AST 结构（可用于调试与单测）
5. testbench 可通过 `+imem=<hexfile> +expect=<u64>` 做自动判定
## Agents Added Memories
- 用 python 不用 python3
- The user's operating system is: darwin
- may use Apple Silicon MPS for acceleration
- [a meta request bout the working process] use `echo $'\a'` to notify the user when waiting for input
