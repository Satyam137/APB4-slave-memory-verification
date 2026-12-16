# APB4 Slave Memory – Design & Verification in SystemVerilog

A layered, class-based SystemVerilog testbench (no UVM) that verifies an AMBA APB4 slave memory with byte strobes, wait states, protection checks and error responses. Simulated with the Vivado 2022.2 simulator (xsim).

**Highlights**
- Constrained-random and directed stimulus, with error injection done through inheritance (child transaction classes override constraints)
- Byte-accurate reference model in the scoreboard that predicts read data and PSLVERR for every transfer
- APB protocol checker in the monitor (7 rules, including hang detection)
- Functional coverage with a covergroup and crosses: **100%** in the `full` test
- 8 bugs planted in the RTL, each switched on with a define. **All 8 are detected** by the testbench.

---

## Repository structure

```
apb4_mem_verif/
├── rtl/
│   └── apb4_slave_mem.sv      # Design under test (with optional planted bugs)
├── tb/
│   ├── apb_if.sv              # Interface + modports
│   ├── apb_pkg.sv             # Package: includes all classes below
│   ├── tb_top.sv              # Top: clock, DUT, test selection
│   ├── env/
│   │   ├── apb_report.sv      # Error counting / message printing
│   │   ├── apb_transaction.sv # Transaction, constraints, error-injection classes
│   │   ├── apb_generator.sv   # Random + directed stimulus
│   │   ├── apb_driver.sv      # APB master BFM
│   │   ├── apb_monitor.sv     # Transfer capture + protocol checker
│   │   ├── apb_scoreboard.sv  # Reference model, checker, coverage
│   │   └── apb_env.sv         # Builds/connects components, end-of-test
│   └── tests/
│       └── apb_tests.sv       # Base test + 7 tests
└── README.md
```

---

## 1. Design under test

`rtl/apb4_slave_mem.sv`

| Feature | Details |
|---|---|
| Protocol | APB4: PSEL/PENABLE/PREADY handshake, PSTRB, PPROT, PSLVERR |
| Data / address | 32-bit data, 32-bit address, 48 words of memory |
| Wait states | 0–3 cycles, pseudo-random (4-bit LFSR) |
| Reset | RW words cleared to 0, read-only words preloaded with `0xC0DE00xx` (xx = word index) |

**Address map**

| Range | Region | Rule |
|---|---|---|
| `0x00 – 0x5F` | RW | Normal read/write |
| `0x60 – 0x7F` | Privileged RW | Needs `PPROT[0] = 1`, otherwise PSLVERR |
| `0x80 – 0xBF` | Read-only | Write gives PSLVERR and memory is unchanged |
| `0xC0` and above | Unmapped | PSLVERR |
| any address with `PADDR[1:0] != 0` | Misaligned | PSLVERR |

An errored write never changes memory. An errored read returns 0.

---

## 2. Testbench architecture

```
+--------------------------- apb_base_test ---------------------------+
|                                                                     |
|   +-------------------------- apb_env ---------------------------+  |
|   |                                                              |  |
|   |  generator --mailbox--> driver ----+                         |  |
|   |  (blueprint /                      |   apb_if (interface)    |  |
|   |   directed)                        v                         |  |
|   |                              +-----------+                   |  |
|   |                              |    DUT    |                   |  |
|   |                              +-----------+                   |  |
|   |                                    |                         |  |
|   |  scoreboard <--mailbox-- monitor <-+                         |  |
|   |  (reference model,       (protocol checker)                  |  |
|   |   coverage)                                                  |  |
|   +--------------------------------------------------------------+  |
+---------------------------------------------------------------------+
```

| Component | Role |
|---|---|
| Transaction | Random fields with constraints (`dist`, `inside`, implication, `solve...before`). Child classes override constraints to inject errors: misaligned, unmapped, read-only write, unprivileged, back-to-back |
| Generator | Random stimulus from a *blueprint* object (polymorphism), plus directed `write()`/`read()` helpers. Sends deep copies over a mailbox |
| Driver | APB master: IDLE → SETUP → ACCESS → wait for PREADY. Supports back-to-back transfers and reset in the middle of traffic |
| Monitor | Rebuilds completed transfers from the bus and checks the APB protocol rules (P1–P7) |
| Scoreboard | Byte-accurate memory model that applies PSTRB, predicts PSLVERR and compares read data. Samples the covergroup |
| Environment | Creates and connects components, waits for the end of the test, detects timeouts and hangs |

**Protocol checks (monitor)**

| ID | Rule |
|---|---|
| P1 | PENABLE never high while PSEL is low |
| P2 | ACCESS phase only after a SETUP phase (or a waited ACCESS) |
| P3 | SETUP is always followed by ACCESS in the next cycle |
| P4 | PADDR, PWRITE, PWDATA, PSTRB and PPROT stay stable from SETUP until PREADY |
| P5 | PSTRB = 0 during reads |
| P6 | PREADY low for no more than 8 cycles (slave hang detection) |
| P7 | No X/Z on PREADY, PSLVERR or PRDATA when a transfer completes |

**Functional coverage:** operation, address region, strobe pattern, wait cycles, error response and privilege bit, plus crosses of operation × region and region × privilege.

---

## 3. Tests

Select a test with `+TEST=<name>` (default: `random`).

| Test | What it does |
|---|---|
| `directed` | Reads the reset values of the whole map, writes a unique pattern to every writable word and reads it back, then accesses the first/last word of every region and beyond |
| `strobe` | All 16 PSTRB combinations on a normal and a privileged address, each followed by a read-back |
| `error` | Error injection with derived transactions (misaligned, unmapped, RO write, unprivileged), then a full read-back to prove nothing was corrupted |
| `b2b` | Back-to-back transfers with zero idle cycles, plus write→read pairs to the same address |
| `reset` | Random traffic with reset asserted in the middle, then a read-back of reset values |
| `random` | 2000 constrained-random transfers |
| `full` | Directed, strobe, error, b2b and random stimulus in a single run |

Every test ends with a scoreboard summary and `TEST PASSED` or `TEST FAILED`.

---

## 4. Results

Results on the clean design. Sample output of the `full` test (`-sv_seed 1`):

```
INFO    [TEST] 0 : Starting test: full
[DRV] 55000 : reset done
--------------------------------------------------------------
 SCOREBOARD SUMMARY
   transfers checked : 2358  (writes=986 reads=1372)
   error responses   : 737
   resets seen       : 1
   functional cov.   : 100.00 %
--------------------------------------------------------------
==============================================================
 TEST PASSED : full  (2358 transfers checked)
==============================================================
```

| Test | Result | Notes |
|---|---|---|
| `directed` | PASS | 150 transfers |
| `reset` | PASS | 447 transfers, 2 resets (reset in the middle of traffic) |
| `full` | PASS | 2358 transfers, 100% functional coverage |

### Bug hunt

The RTL contains 8 deliberately planted bugs, all disabled by default. Each one was switched on separately and the `full` test was run against it. **All 8 runs ended in `TEST FAILED`.**

| Define | Planted bug | Detected | Checker that catches it |
|---|---|---|---|
| `BUG_STRB_LANE` | PSTRB[3] writes byte lane 2 | Yes | Scoreboard: read data mismatch |
| `BUG_RO_WRITE` | Writes to the read-only region are accepted | Yes | Scoreboard: PSLVERR mismatch |
| `BUG_PRIV_CHECK` | PPROT[0] is ignored | Yes | Scoreboard: PSLVERR mismatch |
| `BUG_MISALIGN` | Misaligned address is not flagged | Yes | Scoreboard: PSLVERR mismatch |
| `BUG_DECODE` | 0xC0 is treated as mapped | Yes | Scoreboard: PSLVERR mismatch |
| `BUG_ERR_WRITE` | Rejected write still changes memory | Yes | Scoreboard: data mismatch on read-back |
| `BUG_RO_INIT` | Wrong reset value at 0xA0 | Yes | Scoreboard: read data mismatch |
| `BUG_WAIT_HANG` | PREADY stuck low | Yes | Monitor: P6 hang check |

### Note: checking the stimulus, not just the result

An early version constrained the address with a single weighted `dist` over the address ranges. One of those ranges was the far-unmapped space, about 4 billion addresses. The solver ignored the weights in practice, and almost every random transfer landed in that range. The test still **passed**, because the DUT correctly returned PSLVERR, but the random traffic was only exercising the error path. The scoreboard summary gave it away: 1712 error responses out of 2358 transfers. The fix was to pick a region first with `dist`, then constrain the address with implication and `solve addr_sel before addr`. After the fix the count was 737 error responses and coverage was 100%.

---

## 5. How to run (Vivado 2022.2 GUI)

1. **Create Project** → RTL Project → do not add sources yet → pick any part (for example `xc7a35tcpg236-1`).
2. **Add Sources → Add or create design sources** → add `rtl/apb4_slave_mem.sv`.
3. **Add Sources → Add or create simulation sources** → add **only these three files**:
   - `tb/apb_if.sv`
   - `tb/apb_pkg.sv`
   - `tb/tb_top.sv`

   Do **not** add the files in `tb/env/` or `tb/tests/`. `apb_pkg.sv` pulls them in with `` `include ``, so adding them separately compiles them twice.
4. **Include path:** Settings → General → Verilog options → *Verilog Include Files Search Paths* → add the `tb` folder.
5. Under *Simulation Sources*, right-click `tb_top` → **Set as Top**.
6. Settings → **Simulation** → *Simulation* tab:
   - `xsim.simulate.runtime*` = `all`. The default 1000 ns would end the test early.
   - `xsim.simulate.xsim.more_options` = `-testplusarg TEST=full -sv_seed 1`
7. **Run Simulation → Run Behavioral Simulation.** The result appears in the Tcl Console.

To run another test or seed, edit `more_options`, then close the simulation (`close_sim`) and launch it again. `relaunch_sim` keeps the old plusargs.

**Enabling a planted bug:** set the compile option and launch again, for example:
```tcl
set_property -name {xsim.compile.xvlog.more_options} -value "-d BUG_STRB_LANE" -objects [get_filesets sim_1]
launch_simulation
```
Afterwards, clear the define with `-value ""`.

**Waveforms:** add `-testplusarg VCD` to `more_options` to dump `tb_top.vcd`, or add the `dut` signals to the waveform window.

### Command line (Vivado tools on PATH)

```
xvlog -sv -i tb rtl/apb4_slave_mem.sv tb/apb_if.sv tb/apb_pkg.sv tb/tb_top.sv
xelab tb_top -s tb_sim -timescale 1ns/1ps
xsim tb_sim -R -testplusarg "TEST=full" -sv_seed 1
```
On Windows, keep the quotes around `TEST=full`.

---

## Tools

- SystemVerilog (IEEE 1800), class-based testbench, no UVM
- Xilinx Vivado 2022.2 simulator (xsim)
