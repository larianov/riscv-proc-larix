# RISC-V 5-stage pipelined CPU (VHDL)

RV32I (without `ebreak`; `fence` / `fence.i` and `wfi` run as no-ops) plus Zicsr machine-mode CSRs, `ecall`, `mret`
and three interrupt sources (external
`irq` pin, CLINT timer and CLINT software interrupt), on a classic
5-stage pipeline (fetch, decode, execute, memory, write-back) with forwarding, a load-use stall, branches resolved
in E and precise interrupts. A UART (115 200 baud, 8N1, 16-byte FIFOs) is memory-mapped at `0x1000_0000`, 32 GPIO
pins at `0x1000_1000`.
See [Pipeline](#pipeline).

The previous **single-cycle** version (every instruction in one clock cycle) is archived in
[`docs/single_cycle/`](docs/single_cycle/README.md): its README and its interactive schematic, as of commit `be9b974`.

Top level (`cpu.vhd`): core, boot ROM, RAM, the CLINT (timer + software interrupt), the UART, the GPIO and the MMIO address decoder. Both memories are **synchronous**
(registered reads, like FPGA block RAM), see [Synchronous memories](#synchronous-memories).

| Port | Dir | Meaning |
|------|-----|---------|
| `clk` | in | clock, everything is rising-edge |
| `rst` | in | synchronous reset: PC ← `0x0000_1000`, CSRs ← 0 |
| `irq` | in | external interrupt, level-sensitive (see [CSRs and interrupts](#csrs-and-interrupts)) |
| `Illegal` | out | 1 while the instruction in **D** is not supported (it flows through as a no-op, nothing traps); also 1 for a bubble in D |
| `tx` | out | UART transmit line (idle high), see [UART](#uart-uartbusvhd) |
| `rx` | in | UART receive line (asynchronous, synchronized inside the UART core) |
| `pins` | inout | 32 GPIO pins (tri-state, high-Z after reset), see [GPIO](#gpio-gpiovhd) |

## Interactive schematic: [`docs/cpu.html`](docs/cpu.html)

One self-contained page (no dependencies) with every RTL block and every wire, in two levels: `cpu` (top level)
and `core`: the 5-stage pipeline (DataPath, controlblock, the hazard unit and Write/ReadBlock flattened into one
schematic, drawn like the textbook figure: F | D | E | M | W, pipeline registers as bars, control lanes on top,
hazard unit at the bottom). Open it in a browser from a
clone (`xdg-open docs/cpu.html`); GitHub shows only its source.

- **Decode an instruction**: type `lw x5, 8(x2)` or a hex word. The page decodes it with a copy of
  `ControlUnit`, writes the control values on the wires, and highlights the path of that one instruction through
  all five stages (mux inputs that are not selected stay dim). Its neighbours decide the hazards, so they are
  set by hand: where rs1 / rs2 come from (register file, forwarded from M or from W), load-use stall, branch
  taken; plus `irq`/`MIE`/`MEIE` and the PC / data address region (MMIO selects in the `cpu` view). The hazard
  unit outputs (Forward, Stall, Flush) are shown on their wires.
- **Walkthroughs**: the pipeline, boot, every instruction class, forwarding, load-use stall, branch flush, CSR
  access (incl. the immediate forms), UART send / receive, interrupt trap, `ecall`, `mret`, illegal instruction, step by step with an explanation (`←` `→`, ▶ to play).
- **Click a block**: entity, file, ports with the signal on each, select encodings, the tests that cover it.
  A pipeline-register bar lists its lanes (one `flopenrc` instance each) and the shared clk / rst / clr / en.
  Click a wire: driver and destinations. Double-click `core` to open it. `/` searches blocks and signals.
- **Links**: the URL keeps the state, e.g. `cpu.html#view=core&asm=lw%20x5,8(x2)&ctx=lu,fa:10&sel=hz`.
- **SVG ↓** downloads the current view.

| Top level (`cpu.vhd`) | Core (`core.vhd`, flattened) |
|---|---|
| ![top level](docs/cpu_top.png) | ![core](docs/cpu_core.png) |

The drawing is data (the JSON model at the top of `cpu.html`), and `tb_ci_cd/check_docs.sh` checks it against
the RTL in CI:
- every entity has exactly the ports of its `rtl/**/*.vhd` (name, direction, width),
- every drawn wire connects pins that are on one RTL net, and every connection in the RTL is drawn (the RTL is
  flattened through `DataPath` / `controlblock`; the logic assignments in `DataPath.vhd` / `controlblock.vhd` are
  drawn as gate / logic blocks; the `flopenrc` instances of one stage boundary are drawn as one bar, each instance
  a lane, and the check also compares each lane's width with the instance's `WIDTH` generic),
- the page's JS decoder gives the same outputs as `ControlUnit.vhd` for all 131 072 opcode / funct3 / funct7
  combinations (+ `rs1` = 0 / 1 for SYSTEM), using a GHDL dump (`tb_ci_cd/controlunit_dump.vhd`).

So a change in the RTL that is not reflected in the page fails CI. To update the drawing, edit the model:
blocks have coordinates and pins per side, wires are routed with `x:` / `y:` moves (see the comment above the
model). Preview images: `chromium --headless --screenshot --window-size=3000,1800 "file://$PWD/docs/cpu.html#view=core&bare&theme=light"`.

| Folder       | Content |
|--------------|---------|
| `rtl/`       | CPU source (`.vhd`), one entity per file: `cpu.vhd` + memory/MMIO/CLINT/UartBus/gpio at the top |
| `rtl/core/`  | `core.vhd`, ReadBlock, WriteBlock, HazardController, flopenrc (pipeline register) |
| `rtl/core/datapath/` | DataPath and its blocks (ALU, regfile, ImmGen, CSR, PC, muxes) |
| `rtl/core/control/`  | controlblock, ControlUnit (instruction decoder) |
| `tb_ci_cd/`  | Automatic tests, one per block, run by CI |
| `tb_zephyr/` | Zephyr smoke test on the whole CPU in GHDL (`smoke/` app, `cpu_zephyr_tb`), run by CI |
| `tb_uni/` | University tasks, not run by CI: `beforeweek6/` (fibonacci program in `hex.hex`, `cpu_fib_tb`) and small programs (`irq/`, `jalr/`, `pipeling/`, `svlv/`) that run from the boot ROM in `observable.vhd` for looking at waveforms; `script.sh` assembles one into `boot.hex` |
| `bootC/` | Boot ROM UART loader (C), its build scripts and `loader/` (Pico USB-UART bridge, `uart.sh`), see [UART loader](#uart-loader-bootc) |
| `zephyrPort/` | Zephyr port (`riscv-port/`: board `de10`, SoC, drivers), the application `app/` and the benchmark scripts `bench/` (`build_all.sh`, `run_board.py`), see [Zephyr](#zephyr) |
| `docs/zephyr/` | Zephyr benchmark results `benchmarks.md` and the raw UART logs from the board `logs/` |
| `docs/`      | Interactive schematic `cpu.html` + preview images; `docs/single_cycle/`: archived single-cycle docs |
| `ip/uart_vhdl/` | UART core, imported from its own project (MIT, own README): `rtl/` is used by `UartBus` |
| `quartus/`   | Quartus projects, one per board: `de10lite/` and `de10nano/` (each with its `.qsf`, `.sdc` and `boot_rom.mif`) |

## Supported instructions

| Type | Instructions |
|------|--------------|
| R | `add sub sll slt sltu xor srl sra or and` |
| I (ALU) | `addi slti sltiu xori ori andi slli srli srai` |
| Load | `lb lh lw lbu lhu` (misaligned `lh`/`lhu`/`lw` read 0) |
| Store | `sb sh sw` (misaligned `sh`/`sw` write nothing) |
| Branch | `beq bne blt bge bltu bgeu` |
| Jump | `jal jalr` |
| U | `lui auipc` |
| SYSTEM | `csrrw csrrs csrrc csrrwi csrrsi csrrci ecall mret` |
| No-ops | `fence fence.i wfi` (decoded, nothing happens) |

Anything else (`ebreak`, SYSTEM funct3 `100`, MISC-MEM funct3 other than `000` / `001`, unknown opcodes / funct3 /
funct7) raises `Illegal` and writes nothing.

## Pipeline

```
        F            D             E              M              W
  PC ─► fetch ─┤├─► decode ─┤├─► execute ─┤├─► memory ─┤├─► write-back ─► rd
       IF/ID ┘    ID/EX ┘      EX/MEM ┘      MEM/WB ┘         │
  ▲                                │ forwarding ◄── ALUResultM, ResultW
  └──── PCTargetE / mtvec / mepc ◄─┘ PCSrcE (branch, jump, trap, mret decided in E)
```

| Stage | What happens | Blocks |
|-------|--------------|--------|
| **F** fetch | next fetch address → instruction memory (`PC` port, one edge ahead), word for PCF back on `instr`, PC + 4, next-PC mux | `pc`, `PCPlus4`, `Pc_mux` |
| **D** decode | decode, read rs1 / rs2, build the immediate | `ControlUnit`, `riscvregfile`, `ImmGen` |
| **E** execute | forwarding, ALU, branch / jump target and decision (`PCSrcE`), CSR read / write, interrupt (`Fin_Irq` from CSRblock) | `MuxHazardForwarding` ×2, `SrcAMux`, `alu_mux`, `alu`, `MuxJalr`, `PCTarget`, `ZeroGen`, `CSRblock`, PCSrc logic, TRAP gate |
| **M** memory | data address on `rez`, store (`WE` / `WD`); the memory registers the load word at the end of M | `WriteBlock` |
| **W** write-back | load word arrives, load formatting, choose the result, write rd | `ReadBlock`, `result_mux`, `riscvregfile` write port |

Pipeline registers: `flopenrc` (`rtl/core/flopenrc.vhd`, generic `WIDTH`): on the rising edge `rst` → 0, else if
`en`: `clr` → 0 (a bubble, all zeros), else q ← d. The IF/ID register has `en = not StallD`, `clr = FlushD`; ID/EX
`clr = FlushE`; EX/MEM `clr = FlushM`; MEM/WB is never cleared and has no ReadData lane (the synchronous memory's
output register plays that role). The control signals are decoded once in D and travel
with their instruction (`RegWriteD → E → M → W`, ..., and `DefineRead` D → E → M, which leaves the core as
`DefineRead_M` so a UART read pops a byte only for a real load); `controlblock` keeps its own ID/EX copies of Branch, Jump,
MRET, MemWrite and the instruction, and the EX/MEM copy of MemWrite.

The register file is written on the **rising** edge, at the end of the W cycle. A read port whose index equals the
write index while `write_en` = 1 (and the index is not `x0`) shows `write_In` directly (write-through bypass), so the
instruction in D still reads the value W writes in the same cycle and W → D needs no forwarding.

### Hazards (`HazardController.vhd`)

| Hazard | Detection | Action | Cost |
|--------|-----------|--------|------|
| RAW, producer in M (ALU result) | `RegWriteM`, `ResultSrcM = 00`, `rdM = rs1E / rs2E ≠ x0` | `ForwardAE / ForwardBE = 10`: ALUResultM | 0 |
| RAW, producer in W | `RegWriteW`, `rdW = rs1E / rs2E ≠ x0` (M has priority) | `ForwardXE = 01`: ResultW | 0 |
| Load-use / CSR-use | instruction in E is a load or CSR read (`ResultSrcE = 01 / 11`) and `rdE = rs1D / rs2D` | `StallF = StallD = 1`, `FlushE = 1` (bubble), then forward from W | 1 cycle |
| Taken branch, jump, `mret` | `PCSrcE = 01 / 11` | `FlushD`, `FlushE` (the two instructions fetched after it) | 2 cycles |
| Interrupt | `TRAP` (in E) | `FlushD`, `FlushE`, `FlushM`, no stall | — |

The forwarded value feeds everything in E that reads a register: ALU inputs, the store data (WriteDataE), the `jalr`
base and the CSR write data. Results of `jal`/`jalr` (PC + 4) and CSR reads are not forwarded from M; a dependent
instruction right after a CSR read is stalled like after a load, and after `jal`/`jalr` the next two instructions
are flushed anyway. There is no branch prediction: fetch always continues at PC + 4.

### Synchronous memories

`bootrom` and `unifiedmem` read on the rising edge (registered outputs, inferable as M10K block RAM), so every read
has one cycle of latency. The pipeline hides it without extra stalls:

- **Fetch.** The core's `PC` port is the *next* fetch address: `PCNext` normally, PCF while F is stalled or during
  reset (`PC <= PCF when StallF = '0' or rst = '1' else PC_Next_F` in `DataPath.vhd`, where `StallF` there is the
  PC enable). The word registered at the edge is therefore the one at PCF, the instruction in F. `PC_OLD` (= PCF)
  goes to MMIO so `intersel` picks the source of the word now on the memory outputs. During reset the core already
  presents `0x0000_1000`, so the first instruction is ready when reset drops.
- **Loads.** The address leaves on `rez` in M; the word comes back on `OUT_OF_MEMORY_DATA` in W. `ReadBlock` sits in
  W and uses `rezW[1:0]` / `funct3W`, and `RdselReg` (`rtl/RdselReg.vhd`) delays MMIO's `RDsel` by one cycle so
  `ReadDatamux` selects the source of the M-stage address. The load-use stall stays one cycle (the value is
  forwarded from W, as before).
- **Stores** write on the edge at the end of M, as before. Reading a word in the same edge it is written is
  unspecified (old or new value).

`quartus/de10lite/riscvproc.sdc` and `quartus/de10nano/riscvproc.sdc` constrain `clk` to 20 ns (50 MHz), the clock the UART generics in `cpu.vhd` assume.

## Block reference

Hierarchy:

```
cpu
├── core
│   ├── DataPath
│   │   ├── pc, PCPlus4, Pc_mux                                  (F: next PC)
│   │   ├── riscvregfile, ImmGen                                 (D)
│   │   ├── MuxHazardForwarding ×2, SrcAMux, alu_mux, alu,       (E)
│   │   │   MuxJalr, PCTarget, ZeroGen, CSRblock
│   │   ├── result_mux                                           (W: register write-back)
│   │   ├── HazardController                                     (forwarding, stall, flush)
│   │   └── flopenrc ×32                                         (IF/ID, ID/EX, EX/MEM, MEM/WB registers)
│   ├── controlblock
│   │   ├── ControlUnit                                          (D)
│   │   └── flopenrc ×6                                          (ID/EX, EX/MEM control)
│   ├── WriteBlock
│   └── ReadBlock                                                (W: load formatting)
├── bootrom
├── unifiedmem
├── MMIO
├── Clint                                                        (mtime, mtimecmp, msip)
├── UartBus                                                      (UART registers)
│   └── uart (ip/uart_vhdl/rtl: uart_tx, uart_rx, uart_transfer, fifo)
├── gpio                                                         (GPIO registers, tri-state pins)
├── interselmux
├── RdselReg                                                     (RDsel M → W)
└── ReadDatamux
```

### Core (`core.vhd`)

| Block | File | What it does |
|-------|------|--------------|
| `core` | `core.vhd` | Wires `DataPath`, `controlblock`, `WriteBlock`, `ReadBlock`. Talks to memory through `PC` (next fetch address) / `instr` (word at PCF) and `PC_OLD` (= PCF, for MMIO), and `rez`/`WD`/`WE` (data, M) / `OUT_OF_MEMORY_DATA` (load word, W). Interrupt inputs: `irq` (external), `mtip_ALARM` (timer) and `msip_IRQ_SOFT` (software), the last two from `Clint`. `DefineRead_M` = the instruction in M is a load (to MMIO). |
| `DataPath` | `DataPath.vhd` | All 32-bit datapath blocks below, the pipeline registers (except the controlblock ones) and the hazard unit. Outputs the instruction in D (`instrD_DATAP`) to the decoder, store data `WD` = WriteDataM, data address `REZ` = ALUResultM, `funct3M`, `FlushE`/`FlushM`, `ValidE`, the fetch address `PC` / `PC_OLD`, `rezW` / `funct3W` for ReadBlock and `Fin_Irq` (an enabled interrupt is pending, from `CSRblock`) for controlblock. Carries the decoder's `DefineRead` D → E → M and outputs it as `DefineRead_M`. Computes the branch condition `br_taken` in E (comparator on the forwarded rs1 / rs2, see below) for controlblock. Passes `irq_ext`, `mtip_ALARM`, `msip_IRQ_SOFT` to `CSRblock`. |
| `controlblock` | `controlblock.vhd` | `ControlUnit` (D) + its ID/EX register for Branch / Jump / MRET / MemWrite / instr (the instr copy is no longer read) and EX/MEM register for MemWrite + `PCsrc` selection (E, branch condition `br_taken` from `DataPath`) + trap: `TRAP = irq_From_Csr · ValidE + EcallE` (E), where `irq_From_Csr` = `Fin_Irq` of `CSRblock` (the enable masking is done there) and `EcallE` = the decoder's `Ecall` through its own ID/EX flop (cleared by `FlushE`). |
| `ControlUnit` | `ControlUnit.vhd` | Combinational decoder of `opcode`, `funct3`, `funct7` (and `rs1` for `csrrs`/`csrrc`/`csrrsi`/`csrrci`, `rs1` + `rs2` for `ecall`) of the instruction in D, see [Control signals](#control-signals). Also `DefineRead` = 1 for the five loads and `Ecall` = 1 for `ecall`. |
| `HazardController` | `HazardController.vhd` | Forwarding selects, stall and flush, see [Hazards](#hazards-hazardcontrollervhd). |
| `flopenrc` | `flopenrc.vhd` | Pipeline register with enable and synchronous clear, generic `WIDTH`. |
| `WriteBlock` | `WriteBlock.vhd` | Store formatting: byte enables `WE[3:0]` from `funct3` and `addr[1:0]`, replicates the byte / half into all lanes of `wD`. Misaligned → `WE = 0000`. |
| `ReadBlock` | `ReadBlock.vhd` | Load formatting, in W: picks byte / half / word at `addr[1:0]`, sign- or zero-extends by `funct3`. Misaligned half / word → 0. |

### Datapath (`DataPath.vhd`)

| Block | File | What it does |
|-------|------|--------------|
| `pc` | `pc.vhd` | PC register (PCF), reset value `0x0000_1000` (boot ROM), `en = not StallF`; reset wins over the stall. |
| `PCPlus4` | `PCPlus4.vhd` | PC + 4. |
| `MuxJalr` | `MuxJalr.vhd` | Base of the jump target: PCE (`JalrReg = 0`, branches / `jal`) or the forwarded rs1 (`JalrReg = 1`, `jalr`). |
| `PCTarget` | `PCTarget.vhd` | base + ImmExt. |
| `ZeroGen` | `ZeroGen.vhd` | Clears bit 0 of the target (needed by `jalr`, harmless for the rest). |
| `Pc_mux` | `Pc_mux.vhd` | Next PC (`PCsrcE`): `00` PCPlus4F, `01` jump/branch target from E, `10` `mtvec` (trap), `11` `mepc` (`mret`). |
| `riscvregfile` | `riscvregfile.vhd` | 32 × 32-bit registers, 2 asynchronous reads (D), 1 write on the **rising** clock edge (W) with write-through bypass to the read ports (same index, `write_en` = 1, not `x0`), `x0` always 0. |
| `MuxHazardForwarding` | `MuxHazardForwarding.vhd` | Operand of E (`ForwardXE`): `00` RDxE from the register file, `01` ResultW, `10` ALUResultM. |
| `ImmGen` | `ImmGen.vhd` | Immediate (`ImmSrc`): `000` I, `001` S, `010` B, `011` J, `100` U. |
| `SrcAMux` | `SrcAMux.vhd` | ALU input A (`ASrc`): `00` RD1, `01` PC (`auipc`), `10` 0 (`lui`). |
| `alu_mux` | `alu_mux.vhd` | ALU input B (`BSrc`): `0` RD2, `1` ImmExt. |
| `alu` | `alu.vhd` | See ALU codes below; `Z` = result is 0 (left open in the core: branches use the comparator in `DataPath`). |
| `CSRblock` | `CSRblock.vhd` | Machine CSRs, trap entry and `mret`, in E, see [CSRs and interrupts](#csrs-and-interrupts). Write data `w_DATA` = forwarded rs1, or the zero-extended uimm `instrE[19:15]` for the immediate forms (`instrE[14]` = 1), CSR number = `instrE[31:20]`, `mepc` ← PCE on a trap, outputs the old CSR value, `mtvec`, `mepc` and `Fin_Irq` = `mstatus.MIE · (MEIE·irq_ext + MTIE·mtip_ALARM + MSIE·msip_IRQ_SOFT)`. |
| `result_mux` | `result_mux.vhd` | Register write data (`Result_Src`): `00` ALU result, `01` load data, `10` PC+4 (`jal`/`jalr`), `11` old CSR value. |

ALU codes (`alu_control`):

| Code | Op | Code | Op |
|------|----|------|----|
| `0000` | add | `0101` | srl |
| `1000` | sub | `1101` | sra |
| `0001` | sll | `0100` | xor |
| `0010` | slt (signed) | `0110` | or |
| `0011` | sltu | `0111` | and |

Shift amount is `B[4:0]`. Unknown codes give 0.

### Top level (`cpu.vhd`)

| Block | File | What it does |
|-------|------|--------------|
| `bootrom` | `bootrom.vhd` | 256-word (1 KiB) ROM in `cpu.vhd` (generic `size`, entity default 64). In simulation loaded from `boot.hex`, in Quartus initialised from `boot_rom.mif` (`ram_init_file`), see [Boot and memory map](#boot-and-memory-map). Two synchronous (registered) read ports: instruction (by `PC`) and data (by address). |
| `unifiedmem` | `unifiedmem.vhd` | 32 768-word (128 KiB) RAM in `cpu.vhd` (generic `size`, entity default 16 384), holds code and data; starts all zero, no file is loaded (generic `size` only). Synchronous (registered) instruction and data reads and byte-enable write, all on the rising edge. |
| `Clint` | `Clint.vhd` | Core-local interruptor: 64-bit `mtime` counter, `mtimecmp`, `msip`; drives `mtip_ALARM` and `msip_IRQ_SOFT` into the core, see [CLINT](#clint-clintvhd). |
| `UartBus` | `UartBus.vhd` | Bus adapter around the UART core of `ip/uart_vhdl/rtl/` (generics in `cpu.vhd`: `freq` 50 MHz, 115 200 baud, 8 data bits, 1 stop bit, no parity, FIFOs of 16). Drives `tx`, reads `rx`, see [UART](#uart-uartbusvhd). |
| `gpio` | `gpio.vhd` | 32 tri-state pins with input, output and output-enable registers plus set / clear / toggle, see [GPIO](#gpio-gpiovhd). Drives / reads `pins`. |
| `MMIO` | `MMIO.vhd` | Address decoder: `intersel` from `PC_OLD` (which memory feeds the instruction), `RDsel` (which source feeds load data), the per-region write enables and the UART read strobe `RE_UART`, see the memory map. |
| `interselmux` | `interselmux.vhd` | Instruction source: `00` boot ROM, `01` RAM, else `0x0000_0000`. |
| `RdselReg` | `RdselReg.vhd` | Register (async reset) that delays `RDsel` one cycle, M → W, to match the synchronous memory read. |
| `ReadDatamux` | `ReadDatamux.vhd` | Load data source: `000` RAM, `001` ROM, `010` UART, `011` PLIC, `100` CLINT, `101` GPIO, else 0. |

## Control signals

Produced by `ControlUnit` in D, then carried to E / M / W with the instruction (`PCsrc` and `TRAP` are computed in E
by `controlblock`). Blank = 0.

| Instruction | RegWrite | ImmSrc | ASrc | BSrc | ALU | MemWrite | ResultSrc | Branch | Jump | JalrReg | CSR |
|-------------|:-:|:-:|:-:|:-:|:-:|:-:|:-:|:-:|:-:|:-:|:-:|
| R-type | 1 | | `00` | 0 | by funct3/7 | | `00` | | | | |
| I-type ALU | 1 | `000` | `00` | 1 | by funct3/7 | | `00` | | | | |
| load | 1 | `000` | `00` | 1 | add | | `01` | | | | |
| store | | `001` | `00` | 1 | add | 1 | | | | | |
| `beq`/`bne` | | `010` | `00` | 0 | sub | | | 1 | | | |
| `blt`/`bge` | | `010` | `00` | 0 | slt | | | 1 | | | |
| `bltu`/`bgeu` | | `010` | `00` | 0 | sltu | | | 1 | | | |
| `jal` | 1 | `011` | | | | | `10` | | 1 | | |
| `jalr` | 1 | `000` | | | | | `10` | | 1 | 1 | |
| `lui` | 1 | `100` | `10` | 1 | add | | `00` | | | | |
| `auipc` | 1 | `100` | `01` | 1 | add | | `00` | | | | |
| `csrrw` | 1 | | | | | | `11` | | | | write, op `01` |
| `csrrs` | 1 | | | | | | `11` | | | | op `10`, write if `rs1 ≠ x0` |
| `csrrc` | 1 | | | | | | `11` | | | | op `11`, write if `rs1 ≠ x0` |
| `csrrwi` / `csrrsi` / `csrrci` | 1 | | | | | | `11` | | | | as `csrrw` / `csrrs` / `csrrc`; write data = uimm, write if uimm ≠ 0 for `si`/`ci` |
| `mret` | | | | | | | | | | | `MRET` = 1 |
| `ecall` | | | | | | | | | | | `Ecall` = 1 (traps in E) |
| `fence` / `fence.i` / `wfi` | | | | | | | | | | | (no-op) |

One more output, not in the table: `DefineRead` = 1 for the five loads (`lb lh lw lbu lhu`), 0 otherwise. It travels to M
and tells MMIO that the access to the UART is a load.

`ecall` is recognised only as the exact encoding `0x00000073` apart from `rd` (funct3 = 0, funct7 = 0, rs1 = rs2 = 0).
`wfi` is a no-op only as the exact encoding apart from `rd` (funct3 = 0, funct7 = `0001000`, rs2 = `00101`, rs1 = 0);
every other SYSTEM funct3 = 0 encoding except `ecall` and `mret` (e.g. `ebreak`, `sret`) raises `Illegal`, and so do
SYSTEM funct3 = `100` and `fence` with funct3 other than `000` / `001`.

Branch condition (`DataPath`, in E, on the forwarded operands, not the ALU): three comparators `br_eq` (rs1 = rs2),
`br_lt` (signed rs1 < rs2), `br_ltu` (unsigned); funct3 picks one (`instrE[14]` = 0 → `br_eq`, else `instrE[13]` = 0 →
`br_lt`, else `br_ltu`) and `br_taken` = that ⊕ funct3[0] (`bne`, `bge`, `bgeu` are the negated forms). The ALU's `Z`
output is not used. In `docs/cpu.html` the five assignments are drawn as one block, `CMP`, beside the ALU.

`PCsrc` priority (`controlblock`, from the ID/EX copies and `br_taken`): `10` if `TRAP`, else `11` if `MRETE`, else `01` if
`BranchE · br_taken` or `JumpE`, else `00`.

## Boot and memory map

On reset the PC is `0x0000_1000`, the start of the boot ROM (`bootrom.vhd`). What is in the ROM depends on where
the CPU runs:

- **On the FPGA** the ROM holds the UART loader from [`bootC/`](bootC/) (`start.S` + `boot.c`, built for
  `0x1000`, at most 256 words). Quartus takes it from `boot_rom.mif` (the `ram_init_file` attribute in
  `bootrom.vhd`), one copy in each project folder `quartus/de10lite/` and `quartus/de10nano/`.
- **In simulation** `cpu.vhd` opens `boot.hex` from the directory the simulation runs in. The CPU-level tests
  (`tb_ci_cd/boot.hex`, also copied by `tb_zephyr/run.sh`) use two instructions that jump straight into the RAM:

```
0x1000: 800002B7   lui  x5, 0x80000
0x1004: 00028067   jalr x0, 0(x5)      -> jump to RAM at 0x8000_0000
```

The program itself lives in the unified RAM (`unifiedmem.vhd`, 128 KiB), which holds both instructions and data.
The RAM is not initialised from a file: it starts all zero. On the board the loader writes the program into it; in
simulation the CPU-level testbenches write `hex.hex` into it during reset through the cpu's own store path (core
store port forced → MMIO → `unifiedmem`).

### UART loader (`bootC/`)

The loader sets `sp` to `0x8002_0000` (top of the RAM) and repeats, over the UART (115 200 baud, 8N1, all words
little-endian):

1. sends `0x27` (ready),
2. receives the magic word `0xA55AAA55`, else back to 1,
3. receives the word count *n*, then *n* words, and stores them from `0x8000_0000` on,
4. receives the CRC-32 (polynomial `0xEDB88320`, the gzip CRC) of those bytes; on a mismatch back to 1,
5. sends `0x72` (done), waits until the TX FIFO is empty, runs `fence.i` and jumps to `0x8000_0000`.

Build and load:

```sh
bootC/build.sh                                       # boot.elf / boot.hex / boot.bin (riscv32-none-elf gcc via nix)
bootC/mif.sh                                         # boot_rom.mif for Quartus (copy it into the quartus/<board>/ folder)
bootC/loader/rp2040_bridge/uart.sh /dev/ttyACM0 app.bin   # send a raw binary, then print the board output
```

`uart.sh` builds the frame (magic, count, data, CRC from `gzip`) and reports `OK` on `0x72`, or a CRC / magic
error when the loader answers `0x27` again. `bootC/loader/rp2040_bridge/` is the firmware for a Raspberry Pi Pico
used as the USB-to-UART adapter (USB CDC ↔ `uart0` on GPIO 0/1, 115 200 baud); its tools are in
`bootC/loader/shell.nix`. The binary's size must be a multiple of 4 bytes.

`MMIO.vhd` decodes addresses:

| Region | Address range | Load data (`RDsel`) | Write enable |
|--------|---------------|---------------------|--------------|
| Boot ROM | `0x0000_1000`–`0x0000_1FFF` | `001` | none (read only) |
| CLINT | `0x0200_0000`–`0x0200_FFFF` | `100` | `We3_4` (byte lanes) |
| PLIC | `0x0C00_0000`–`0x0FFF_FFFF` | `011` | `We_3` |
| UART | `0x1000_0000`–`0x1000_00FF` | `010` | `WE_2` (1 bit: any byte enable set); read strobe `RE_UART` = `DefineRead_M` |
| GPIO | `0x1000_1000`–`0x1000_10FF` | `101` | `We_5` (1 bit: any byte enable set) |
| RAM | `0x8000_0000`– | `000` | `WE3M_1` (byte lanes) |

Anything else gives `RDsel = 111` (ReadDatamux returns 0) with no write enable. The CLINT (`Clint_RD` → `ReadDatamux`,
`We3_4` → `Clint`), the UART (`MEMUART` → `ReadDatamux`, `WE_2` / `RE_UART` → `UartBus`) and the GPIO (`MEMGPIO` →
`ReadDatamux`, `We_5` → `WE_GPIO` → `gpio`) are connected. The PLIC is not connected (read data 0, `We_3` open).

Instruction fetch: `interselmux` takes the boot ROM when PCF (`PC_OLD`) is in the ROM range, the RAM when
PCF ≥ `0x8000_0000`, and `0x00000000` otherwise. Load data goes through `ReadDatamux`, selected by `RDsel`
delayed one cycle in `RdselReg`.

The RAM and ROM index with `address mod size`, so e.g. a store to the ROM range would hit a RAM word if
MMIO did not block it.

### CLINT (`Clint.vhd`)

Registers, at `0x0200_0000` + offset (`Clint` gets `rez[15:0]`, MMIO gates the write enable to the CLINT range):

| Offset | Register | Meaning |
|--------|----------|---------|
| `0x0000` | `msip` | bit 0 = software interrupt pending → `msip_IRQ_SOFT`; other bits read 0 |
| `0x4000` / `0x4004` | `mtimecmp` low / high | timer compare value, all ones after reset (no timer interrupt) |
| `0xBFF8` / `0xBFFC` | `mtime` low / high | 64-bit counter, +1 every clock, 0 after reset |

Any other offset reads 0 and ignores writes.

- Only **word** writes (`sw`, `WE = 1111`) change a register; `sb` / `sh` to the CLINT are ignored. Writing one half
  of `mtime` replaces that half; the counter still ticks in that cycle.
- Reads are registered on the rising edge, like the memories, so they line up with `RdselReg` and the load word
  arrives in W.
- `mtip_ALARM` = `mtime ≥ mtimecmp` (unsigned, 64 bit), registered: it follows the registers one cycle late.
  Software clears it by writing a larger `mtimecmp`. `msip_IRQ_SOFT` = `msip` bit 0, cleared by writing 0.
- Reset is **asynchronous** here (the rest of the CPU resets synchronously).

### UART (`UartBus.vhd`)

`UartBus` wraps the UART core from `ip/uart_vhdl/rtl/` (TX and RX FIFOs, two-flop synchronizer on `rx`, see
[`ip/uart_vhdl/README.md`](ip/uart_vhdl/README.md)). It gets the full address `rez`, but decodes only
`address[3:0]`, so the registers repeat every 16 bytes in `0x1000_0000`–`0x1000_00FF`:

| Offset | Access | Meaning |
|--------|--------|---------|
| `0x0` | store | push `WD[7:0]` into the TX FIFO (any `sb`/`sh`/`sw` at offset 0; WriteBlock copies the byte into lane 0) |
| `0x0` | load | pop one byte from the RX FIFO; the load returns it zero-extended |
| `0x4` | load | status, bits 31:6 = 0 |
| other | load | the last byte popped from the RX FIFO, nothing is popped |
| other | store | ignored |

Status bits (offset `0x4`):

| Bit | Name | Meaning |
|-----|------|---------|
| 0 | `rx_empty_fifo` | RX FIFO is empty (nothing to read) |
| 1 | `tx_fifo_full` | TX FIFO is full (a store now is dropped) |
| 2 | `tx_busy` | a frame is being sent |
| 3 | `rx_uart_err` | parity or framing error, cleared by the next good frame |
| 4 | `rx_fifo_err` | the last pop found the RX FIFO empty |
| 5 | `tx_fifo_err` | the last push found the TX FIFO full |

Timing, as for the memories: MMIO decodes the address in M. `RE_UART` = `DefineRead_M` there, so only a load pops
the RX FIFO (a store or any other instruction with an address in the UART range does not). The FIFO registers the
byte on that edge, and `UartBus` registers the status word on the same edge, so the read data arrives in W,
selected by `RdselReg` / `ReadDatamux` like any other load. Popping an empty FIFO sets `rx_fifo_err` and the load
returns the previous byte. When the RX FIFO overflows, the oldest byte is overwritten. The UART's reset is
synchronous (`rst`).

The UART has no interrupt output; software polls the status word.

### GPIO (`gpio.vhd`)

32 pins on the `pins` port of `cpu`. Pin *i* is driven with `OUT[i]` when `OE[i]` = 1, else it is high-Z and can be
read as an input. `gpio` gets the full address `rez`, but decodes only `address[4:2]`, so the registers repeat every
32 bytes in `0x1000_1000`–`0x1000_10FF`:

| Offset | Register | Access | Meaning |
|--------|----------|--------|---------|
| `0x00` | `IN` | load | pin levels after a two-flop synchronizer (stores ignored) |
| `0x04` | `OUT` | load / store | output values |
| `0x08` | `OE` | load / store | output enable, 1 = pin is an output |
| `0x0C` | `SET` | store | `OUT` ← `OUT or WD` (reads 0) |
| `0x10` | `CLR` | store | `OUT` ← `OUT and not WD` (reads 0) |
| `0x14` | `TOGGLE` | store | `OUT` ← `OUT xor WD` (reads 0) |
| `0x18`, `0x1C` | — | | read 0, stores ignored |

- A store writes the whole `WD` word whatever the byte enables: `WE_GPIO` is 1 when any of them is set, and
  `WriteBlock` replicates a byte / half into every lane, so `sb x, 0x04(...)` writes that byte into all four bytes of
  `OUT`. Use `sw`.
- Reads are registered on the rising edge, like the memories (the load word would arrive in W). `IN` lags the pins
  by the two synchronizer flops. `RD` → `MEMGPIO` → `ReadDatamux` input `101`.
- Synchronous reset (`rst`): `OUT` = `OE` = 0, so all pins are inputs (high-Z).

## CSRs and interrupts

`CSRblock.vhd` (inside `DataPath`) holds the machine-mode CSRs. Supported instructions: `csrrw`, `csrrs`,
`csrrc`, their immediate forms `csrrwi`, `csrrsi`, `csrrci` (write data = 5-bit uimm in the rs1 field, zero-extended;
chosen by `instrE[14]` in `DataPath`), `ecall` and `mret`. `csrrs`/`csrrc` with `rs1 = x0` and `csrrsi`/`csrrci` with
uimm = 0 only read the CSR. `ebreak` is illegal.

| CSR | Address | Implemented bits |
|-----|---------|------------------|
| `mstatus` | `0x300` | bit 3 `MIE`, bit 7 `MPIE` |
| `mie` | `0x304` | bit 3 `MSIE`, bit 7 `MTIE`, bit 11 `MEIE` |
| `mtvec` | `0x305` | all 32 bits, direct mode only (the value is the handler address) |
| `mepc` | `0x341` | all 32 bits |
| `mcause` | `0x342` | all 32 bits, set on a trap: `0x8000_000B` external, `0x8000_0003` software, `0x8000_0007` timer, `0x0000_000B` `ecall` |
| `mip` | `0x344` | bit 3 `MSIP` = `msip_IRQ_SOFT`, bit 7 `MTIP` = `mtip_ALARM`, bit 11 `MEIP` = `irq`; read only |

Any other CSR number reads 0 and ignores writes. Everything is 0 after reset.

There are three level-sensitive interrupt sources:

| Source | Input of `core` | Enable | Pending bit | `mcause` |
|--------|-----------------|--------|-------------|----------|
| external | `irq` (pin of `cpu`) | `mie.MEIE` (bit 11) | `mip.MEIP` | `0x8000_000B` |
| software | `msip_IRQ_SOFT` (CLINT `msip`) | `mie.MSIE` (bit 3) | `mip.MSIP` | `0x8000_0003` |
| timer | `mtip_ALARM` (CLINT `mtime ≥ mtimecmp`) | `mie.MTIE` (bit 7) | `mip.MTIP` | `0x8000_0007` |

`CSRblock` computes `Fin_Irq` = `mstatus.MIE` and (some source is pending and its `mie` bit is 1). When `Fin_Irq` = 1
and the instruction in E is not a bubble (`ValidE`), `controlblock` raises `TRAP` and the trap is taken in E:

- the instruction in E is the interrupted one: `mepc` ← its PC (PCE), `mcause` ← the code of the pending and
  enabled source with the highest priority (external > software > timer, as in the RISC-V privileged spec),
  `MPIE` ← `MIE`, `MIE` ← 0,
- it and the two younger instructions (D, F) are flushed (`FlushM`, `FlushE`, `FlushD`): no register write, no
  store; the two older instructions in M and W complete, so the trap is precise,
- PC ← `mtvec`.

`ecall` is a synchronous trap: `ControlUnit` raises `Ecall` in D, it goes to E in its own ID/EX flop (`EcallE`,
cleared by `FlushE`, so an `ecall` behind a taken branch does not trap) and `TRAP = irq_From_Csr · ValidE + EcallE`.
The trap is taken exactly like an interrupt (same flushes, PC ← `mtvec`, `MPIE` ← `MIE`, `MIE` ← 0), with
`mepc` ← the PC of the `ecall` itself and `mcause` ← `0x0000_000B` (environment call from M-mode). The handler must
add 4 to `mepc` before `mret`, or the `ecall` runs again. `CSRblock` picks the cause from `Fin_Irq`: if an enabled
interrupt is pending in the same cycle, `mcause` gets the interrupt code instead, and since `mepc` still points at
the `ecall`, it runs again after that handler returns. `ecall` traps even with `mstatus.MIE` = 0.

`mret` (in E): PC ← `mepc`, `MIE` ← `MPIE`, `MPIE` ← 1, and the two younger instructions are flushed. The trap has priority over `mret`, branches and jumps.
Every source must be cleared before `mret`, or the handler is entered again: the timer by writing a later
`mtimecmp`, the software interrupt by writing 0 to `msip`. The external `irq` has no acknowledge from software yet,
so its source must drop it.

## Zephyr

The CPU runs Zephyr (v4.5.0-6191-gc22f7f2ba5f1, tickless): board `de10`, SoC, UART and GPIO drivers in
[`zephyrPort/riscv-port/`](zephyrPort/riscv-port/), loaded into RAM over the UART by the boot ROM loader
([`bootC/`](bootC/)). Measured on the board at 50 MHz; a cycle is a CPU clock (the CLINT `mtime` counts every
clock).

Benchmarks: every benchmark of `zephyr/tests/benchmarks` that can run on this CPU (latency_measure, swap,
sys_kernel, Thread-Metric, sched, the ready / wait queue variants, timeout_mgmt, memory allocators, posix threads,
data structures, footprints), built by [`zephyrPort/bench/build_all.sh`](zephyrPort/bench/build_all.sh) and run on
the board by [`zephyrPort/bench/run_board.py`](zephyrPort/bench/run_board.py). All tables, the setup and how to
reproduce: [`docs/zephyr/benchmarks.md`](docs/zephyr/benchmarks.md); raw UART logs:
[`docs/zephyr/logs/`](docs/zephyr/logs/) (`summary.txt` lists the result of every run). The main numbers:

| What | Result |
|---|---|
| Context switch (`k_yield`, thread to thread) | 127 cycles (2.5 µs) |
| Raw `z_swap` | 74 cycles |
| Return from ISR to the interrupted thread / to another thread | 51 / 86 cycles |
| Timer interrupt, whole round trip | 1201 cycles |
| Semaphore give / take, no waiter | 34 / 34 cycles |
| Semaphore give that wakes a thread (with switch) | 197 cycles |
| Thread create / start | 279 / 244 cycles |
| `k_heap` alloc / free | 556 / 531 cycles |
| Thread-Metric preemptive scheduling, per 30 s | ≈ 7.17 M |
| Kernel image with threads, timers, sems, mutexes, heap, work queue, libc | 35 780 B of the 128 KiB RAM |

Kernel test suites (logs: [`kernel_common.log`](docs/zephyr/logs/kernel_common.log), [`kernel_context.log`](docs/zephyr/logs/kernel_context.log)): `kernel_common` passes all 12 suites (74 tests); `kernel_context`
passes except `test_cpu_idle` and `test_cpu_idle_atomic`, see [Known gaps](#known-gaps).
`app_kernel` and `kernel_latency` do not fit into the RAM, and the SMP, userspace and ARM-only benchmarks cannot
run on this CPU.

The application in [`zephyrPort/app/`](zephyrPort/app/) (C++20, full libc++) is a Morse decoder: a button on
GPIO pin 31 (active low, `gpio-keys` in polling mode, 5 ms debounce) is read by `ButtonS`, `Time_Signals_Converter`
turns press / release times into dots and dashes, `FromSigToUart` prints the decoded letters on the UART, and the LED
on GPIO pin 2 follows the button. The button and the LED are set in `app.overlay` (aliases `button0` / `led0`).

## Run the tests

```sh
./tb_ci_cd/run.sh                  # everything: PASS/FAIL per run, exit code 1 on any failure
./tb_ci_cd/run.sh alu_tb core_tb   # only these testbenches
SEEDS="1 2 3 4 5" ./tb_ci_cd/run.sh   # more seeds for the random tests (default 1 2 3)
```

Needs `ghdl`, and `node` for the docs check (skipped without it). The RTL file list (dependency order) is in
`tb_ci_cd/rtl.list`; `run.sh`, `synth_check.sh` and `ci.yml` all read it. What `run.sh` does:

1. Analyzes `rtl/**/*.vhd` with `--std=93c`: the Quartus project has no `VHDL_INPUT_VERSION`, so Quartus compiles the
   RTL as VHDL-93, and VHDL-2008-only code in `rtl/` must fail here, not in Quartus.
2. Analyzes everything as VHDL-2008 (the testbenches need it) and runs every `tb_ci_cd/*_tb.vhd`, once per seed
   if the testbench has a `G_SEED` generic. A testbench can list generic variants in a header line
   `-- RUN_VARIANTS: -gA=1 -gA=2 ...`; each variant is run with every seed (`core_irq_tb` uses it for `G_SRC`,
   `uartbus_tb` for `G_CPU_CFG`). A header line `-- RUN_DIR: <folder>` runs the testbench in that folder of
   `tb_ci_cd/`, so `cpu.vhd`'s boot ROM loads its `boot.hex` from there (`cpu_periph_tb`).
3. A run is PASS only if the exit code is 0, the testbench printed `TEST PASSED` and there is no `[ERROR]` line.
   A crash, a hang (wall-clock limit `WALL`, default 300 s) or a testbench that stops early has no marker and fails.

The testbenches use `tb_ci_cd/tb_pkg.vhd` (checks, logging, watchdog, `tb_finish`, seeded random, scoreboard),
`tb_ci_cd/riscv_ref_pkg.vhd` (reference decode / ALU / immediates written from the tables in this README) and the
UART line model `ip/uart_vhdl/sim/tb/uart_bfm_pkg.vhd` (`uartbus_tb`, `cpu_periph_tb`). Each one:

- states its verification plan in the header (features from this README → how they are checked),
- computes the expected values from the spec with its own model, not by copying the RTL,
- has a watchdog, ends itself with `tb_finish`, and counts coverage of the corners it is meant to hit,
- deliberately injects at least one wrong prediction (`[XERR ]` lines, "injected errors caught") to prove its
  checks can fail.

A new test = a new `tb_ci_cd/<name>_tb.vhd` (entity name = file name) built the same way; it is picked up
automatically. A new RTL file must be added to `tb_ci_cd/rtl.list` (in dependency order) and drawn in
`docs/cpu.html` (the docs check says what is missing).

The `cpu_periph_tb` program is `tb_ci_cd/cpu_periph/prog.s`; after changing it, rebuild `hex.hex` (committed, so CI
needs no assembler):

```sh
nix shell nixpkgs#llvm -c ./tb_ci_cd/cpu_periph/build.sh   # llvm-mc, rv32i without relaxation, max 512 bytes
```

Other checks (CI runs them too):

```sh
bash ip/uart_vhdl/sim/run_ghdl.sh   # UART core regression: FIFO and 8N1 / 8E1 / 8O2 / 7E1 at several baud rates
sh tb_ci_cd/synth_check.sh          # ghdl --synth of cpu: fails on errors, latches, multiple drivers
```

Zephyr on the whole CPU (CI job `zephyr-sim`): `build.sh` builds `tb_zephyr/smoke` for the board `de10` into
`smoke.hex` (needs the west workspace in `zephyrPort/`, runs in its `shell.nix`), `run.sh` loads it into the RAM,
boots it and checks the UART output for the banner, the result line and `SMOKE PASS` (~1.5 M cycles, ~1 min):

```sh
tb_zephyr/build.sh
sh tb_zephyr/run.sh
```

Fibonacci program on the whole CPU (the old university task, not in CI), expects fib(20) = 6765 in a0:

```sh
cd tb_uni/beforeweek6
for f in $(grep -v '^#' ../../tb_ci_cd/rtl.list); do ghdl -a --std=08 ../../rtl/$f.vhd; done
ghdl -a --std=08 cpu_fib_tb.vhd && ghdl --elab-run --std=08 cpu_fib_tb --assert-level=error
```

## What is tested (`tb_ci_cd`)

| Test | Covers |
|------|--------|
| `alu_tb` | every code incl. the 6 unused ones, corner operands (0, ±1, min/max, `AA..`/`55..`, shift amounts 0/1/31 with garbage in `B[31:5]`) × all codes, 20k random; bit-level reference model; zero flag; coverage of carry, borrow, signed≠unsigned compare, `sra` of negatives |
| `immgen_tb` | I/S/B/J/U: the test encodes a chosen immediate (range ends, powers of two, random) into an instruction with random other fields and expects it back |
| `small_blocks_tb` | `pc` (sync reset to `0x1000` with all-ones on `PCNext`, reset mid-run, `en` = 0 holds, reset wins over stall), `PCPlus4`, `PCTarget`, `ZeroGen`, `MuxJalr`, `Pc_mux`, `alu_mux`, `SrcAMux`, `result_mux`, `MuxHazardForwarding`: every select with distinct random inputs; `flopenrc` (32 and 1 bit): reset, load, flush, stall, `clr` ignored while stalled; `RdselReg`: asynchronous reset (clears without a clock edge, no load while held), one-cycle delay, holds between edges, reset mid-run |
| `readblock_tb` | every funct3 × offset × directed + random words: lb/lh/lw/lbu/lhu, sign/zero extension, misaligned → 0 |
| `writeblock_tb` | every MemWrite × funct3 × offset × directed + random data: byte enables, lane data, misaligned → no write |
| `riscvregfile_tb` | all registers, x0 hard-wired, write enable, write on the **rising** edge (`write_In` changed after the falling edge must be the stored value), write-through bypass in the same cycle (follows `write_In`, never for `x0`, never with `write_en` = 0, not on the port reading another register), both ports, 5000 random writes/reads vs. a shadow model |
| `bootrom_tb` | `boot.hex` loaded by the test itself + the two boot instructions from this README, both ports addressed differently, synchronous reads (outputs hold until the edge), wraparound, byte offsets, random addresses |
| `unifiedmem_tb` | file contents on both ports, synchronous reads (outputs hold until the edge), every byte-enable combination, data write visible on the instruction port from the next edge, read-during-write accepts old or new word, random writes/reads vs. a shadow model |
| `mmio_tb` | every region at base−1 / base / end / end+1 × all 16 `MemWrite` values (RAM, UART and CLINT get the byte lanes), random addresses near region edges, instruction source, every select code of `interselmux` and `ReadDatamux` |
| `controlunit_tb` | **all** 131 072 opcode/funct3/funct7 combinations (SYSTEM also `rs1` = 0/1/31 × `rs2` = 0/1/2/5/31, others random `rs1` / `rs2`) vs. the control table above: every field of legal instructions incl. `ecall` (`Ecall` only), `wfi` / `fence` / `fence.i` no-ops and `csrrwi` / `csrrsi` / `csrrci`; illegal ones (`ebreak`, `sret`, other fence funct3, SYSTEM funct3 100, …) must not write, branch, jump or trap |
| `hazardcontroller_tb` | forwarding from M (ALU results only) and W, M over W, never x0; load/CSR-use stall (StallF = StallD, bubble in E); flush D/E on a taken branch/jump and on `mret`; trap flushes D/E/M without stalling; 50k random vectors |
| `controlblock_tb` | pipelined control, cycle by cycle: decode of `instrD` vs. the control table (every opcode × funct3, 20k random), branch/jump/`mret` moved D→E and decided in E with `br_taken` (a branch jumps iff `br_taken` = 1, `br_taken` without a branch does nothing), `PCsrc` priority, `TRAP` = irq_From_Csr·ValidE + EcallE (ecall traps in E even on ValidE = 0 or with an irq, a flushed ecall does not trap), `Mem_Write` D→E→M with `FlushE`/`FlushM`, reset mid-run |
| `csrblock_tb` | reset with all inputs active, write/set/clear on every CSR and unknown ones, `mip` (all 8 combinations of the three inputs) read only, trap/`mret` state, trap wins over `mret` and CSR writes; every `mstatus.MIE` × `mie` (MEIE/MTIE/MSIE) × pending combination: `Fin_Irq` and the `mcause` priority (external > software > timer), a trap with `Fin_Irq` = 0 (ecall) → `mcause` `0x0000_000B`; 20k random cycles vs. a CSR model, reset mid-run |
| `clint_tb` | reset values (`mtimecmp` all ones, no `mtip`), every register read/write, `mtime` ticking with carry into the high word, writing one half of `mtime`, registered reads, `mtip` = `mtime ≥ mtimecmp` at the boundary, `msip`; random cycles with `mtimecmp` near `mtime` so `mtip` toggles often, reset mid-run |
| `core_tb` | synchronous instruction / data memory models (fetch address one word ahead of `PC_OLD`, reset vector presented during reset); ~1800-instruction random program per seed vs. an RV32I instruction model (no timing): all R/I ops, all loads/stores incl. misaligned, all six branches (taken and not; for every funct3 equal operands, operands differing in one bit and in the sign bit only, signed ≠ unsigned order, from a directed block after the prologue), jal/jalr, lui/auipc, `csrrw`/`csrrs`/`csrrc` and `csrrwi`/`csrrsi`/`csrrci` (zimm), `fence` / `fence.i` / `wfi` as no-ops, `ecall` (precise trap, `mepc` = its PC, `mcause` `0x0000_000B`, `mret`; never on the wrong path), illegal instructions as no-ops; hazards counted and required: dependences at distance 1/2/3, load-use, CSR-use, store data / branch operands / `jalr` base from the previous instruction. Checked as two ordered streams: every register write (register file write port) and every store (`rez`/`WE`/`WD`); final register dump through stores; no extra / lost / wrong-path events, no deadlock, CPI < 3. The data memory keeps stores (256 words, address mod 1 KiB) and the model keeps its own copy: store → load pairs through the same base at distance 1 / 2 with byte offsets 0..3 (lane merging), loads of stored words required; counted loops with a backward `bne` / `blt` / `bltu` (x30 as counter), backward branches taken and not taken required |
| `core_irq_tb` | run once per source (`G_SRC`: external, timer, software), the program enables only that one and the two other inputs get random noise that must never trap; small program with handler, random `irq` with bursts: precise traps (the model takes the trap exactly at the `mepc` the handler stored, so every store before/after it must match), trap only with `MIE` and the source's `mie` bit, `mcause` per source / `mstatus`, no re-entry while `MIE` = 0, `mret`, immediate re-entry if `irq` is still high, traps at every loop instruction incl. `jal`; a held `irq` must trap within 12 cycles; handler entry only after `irq` = 1 |
| `cpu_boot_tb` | whole `cpu`, reset in the halt loop and in the middle of the program: boot `0x1000` → `0x8000_0000`, `hex.hex`: ROM read via `lw`, RAM sw/sb/sh merge, misaligned `lh` → 0, store to ROM is dropped and does not hit the aliased RAM word, `auipc` in RAM, halt; checked as the ordered stream of register writes |
| `cpu_periph_tb` | whole `cpu` running `cpu_periph/prog.s` at 50 MHz, i.e. how `cpu.vhd` wires the peripherals: GPIO (OE / OUT drive the pins, `IN` reads input pins and outputs back, OUT / OE read back, SET / CLR / TOGGLE, OE = 0 releases the pins, never `X` on a pin); UART TX (`sb` / `sw` at offset 0 → 8N1 frames at 115 200 baud checked by a UART line model, a store at another offset sends nothing); UART RX (status polling, `lbu` pops in order, echo, load at another offset does not pop, empty pop returns the last byte and sets `rx_fifo_err`); CLINT (`mtime` counts, `mtimecmp` reset value, timer trap `mcause` `8000_0007`, software trap `8000_0003`); `irq` pin trap `8000_000B` and `mip.MEIP`; random `irq` noise while `MIE` = 0 or `MEIE` = 0 must never trap. Checked as the ordered stream of stores to the unmapped mailbox `0x7FFF_FFFC` plus the decoded `tx` frames and the pins |
| `uartbus_tb` | `UartBus` alone (fast config and the `cpu.vhd` config 50 MHz / 115 200): status after reset and every status bit (31:6 = 0), push only at offset 0 (also the alias `0x10`, `0xF0`), `WD[31:8]` ignored, stores at offsets 1..15 ignored, a load never pushes; `tx_busy`; 24 back-to-back pushes: the first 16..18 bytes are sent in order, `tx_fifo_full` / `tx_fifo_err`; RX in order, read data registered, pop only with `RE` = 1 at offset 0, other offsets return the last byte, empty pop → previous byte + `rx_fifo_err`; RX overflow keeps the newest 16..17; `rx_uart_err` after a broken stop bit, cleared by a good frame; random traffic both ways; reset while a frame is sent (no frame after it). Frames on `tx` decoded by the UART line model |
| `gpio_tb` | `gpio` alone: reset (OUT = OE = 0, all pins released), every register (IN / OUT / OE / SET / CLR / TOGGLE / unused), registered reads, every pin after every edge (driven with OUT when OE = 1, else `Z`: the test drives `Z` / 0 / 1 on inputs so a pin driven by mistake shows up), IN through the synchronizer (at most 3 cycles late, exact when the pin was stable), outputs read back through IN; 20k random cycles, reset mid-run |
| `check_docs.sh` | `docs/cpu.html` matches the RTL: ports, netlist, decoder (see [Interactive schematic](#interactive-schematic-docscpuhtml)) |

Everything is checked through ports where possible. The pipelined core has no retire port, so `core_tb` and
`cpu_boot_tb` read the register file write port, and `cpu_boot_tb` the PC, with VHDL-2008 external names (read only);
`cpu_fib_tb` (in `tb_uni/beforeweek6`) and `cpu_zephyr_tb` (in `tb_zephyr`) use external names too. The core tests check architectural results, not cycles: a
pipeline must give the same results as executing one instruction at a time. `Illegal` is a decode-stage flag that is
also 1 for pipeline bubbles, so it is only checked in `controlunit_tb` / `controlblock_tb`.

Open points the README does not define, so the tests leave them unchecked: ImmGen `ImmSrc` 101–111, `SrcAMux`
select `11`, ReadBlock output for funct3 011/110/111, register values before the first write, a register write
during reset, `CSROp` = 00 with `CSRwrite` = 1, CLINT sub-word writes and CLINT read-during-write, GPIO address aliasing above `0x1000_101C`
and GPIO `sb` / `sh`, `UartBus` read data at an "other" offset before the first pop and whether a frame with a
framing error is stored. The UART core is verified by its own regression in `ip/uart_vhdl/sim/` (copied from the
`uart_vhdl` project, without the board example). `writeblock_tb` assumes funct3 011–111 with `Mem_Write` = 1 writes
nothing.

CI (`.github/workflows/ci.yml`) runs on every push / pull request: `tb_ci_cd/run.sh` (including the docs check), the
UART core regression (`ip/uart_vhdl/sim/run_ghdl.sh`) and the synthesis check (`tb_ci_cd/synth_check.sh`), plus the
Zephyr smoke test in two jobs: `zephyr-build` (`tb_zephyr/build.sh`) and `zephyr-sim` (`tb_zephyr/run.sh`).

## Known gaps

Things that are not in step with the RTL yet:

- `wfi` is a no-op, so the CPU never waits for an interrupt: Zephyr's idle thread spins, and the `kernel_context`
  tests `test_cpu_idle` / `test_cpu_idle_atomic` fail: `k_cpu_idle()` returns before the timer interrupt
  ("The CPU was waken spuriously too many times").
- `controlblock` still registers `instrE` (its ID/EX instr lane) but nothing reads it since the branch condition moved
  to `DataPath`; synthesis removes it.
