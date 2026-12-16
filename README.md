# APB4 Slave Memory – Design & Verification (SystemVerilog)

A layered, class-based SystemVerilog testbench (no UVM) that verifies an AMBA APB4 slave memory with byte strobes, wait states, protection checks and error responses.

## 1. Design under test (`rtl/apb4_slave_mem.sv`)

| Feature | Details |
|---|---|
| Protocol | APB4: PSEL/PENABLE/PREADY handshake, PSTRB, PPROT, PSLVERR |
| Data / address | 32-bit data, 32-bit address, 48 words of memory |
| Wait states | 0–3 cycles, pseudo-random (4-bit LFSR) |
| Reset | RW words cleared to 0, read-only words preloaded with `0xC0DE00xx` (xx = word index) |

**Address map**

| Range | Region | Rule |
|---|---|---|
| `0x00 – 0x5F` | RW | normal read/write |
| `0x60 – 0x7F` | Privileged RW | needs `PPROT[0] = 1`, else PSLVERR |
| `0x80 – 0xBF` | Read-only | write → PSLVERR, memory unchanged |
| `0xC0` and above | Unmapped | PSLVERR |
| any address with `PADDR[1:0] != 0` | Misaligned | PSLVERR |

An errored write never changes memory. An errored read returns 0.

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

| File | Purpose |
|---|---|
| `tb/apb_if.sv` | Interface with `DUT`, `DRV`, `MON` modports |
| `tb/env/apb_transaction.sv` | Transaction with constraints (`dist`, `inside`, implication). Also the error-injection child classes that override constraints |
| `tb/env/apb_generator.sv` | Random stimulus from a *blueprint* object (polymorphism), plus directed `write()`/`read()` helpers. Sends deep copies |
| `tb/env/apb_driver.sv` | APB master: IDLE → SETUP → ACCESS → wait for PREADY. Supports back-to-back transfers and reset in the middle of traffic |
| `tb/env/apb_monitor.sv` | Rebuilds completed transfers and **checks the APB protocol rules** (P1–P7) |
| `tb/env/apb_scoreboard.sv` | Byte-accurate memory model that applies PSTRB, predicts PSLVERR, compares read data. Has a **covergroup** |
| `tb/env/apb_env.sv` | Builds and connects components, end-of-test and timeout/hang detection |
| `tb/tests/apb_tests.sv` | Test library (base test + 7 derived tests) |
| `tb/tb_top.sv` | Clock, DUT, interface, test selection with `+TEST=<name>` |

**Protocol checks done by the monitor**

| ID | Rule |
|---|---|
| P1 | PENABLE never high while PSEL is low |
| P2 | ACCESS phase only after a SETUP phase (or a waited ACCESS) |
| P3 | SETUP is always followed by ACCESS in the next cycle |
| P4 | PADDR, PWRITE, PWDATA, PSTRB and PPROT are stable from SETUP until PREADY |
| P5 | PSTRB = 0 during reads (APB4 rule) |
| P6 | PREADY low for no more than 8 cycles (slave hang detection) |
| P7 | No X/Z on PREADY, PSLVERR or PRDATA when a transfer completes |

## 3. Tests

| `+TEST=` | What it does |
|---|---|
| `directed` | Reads reset values of the whole map; writes a unique pattern to every writable word and reads it back; reads and writes the first/last word of every region and beyond |
| `strobe` | All 16 PSTRB combinations on a normal and a privileged address, each followed by a read-back |
| `error` | Error injection with derived transactions (misaligned, unmapped, RO write, unprivileged), then a full read-back to prove nothing was corrupted |
| `b2b` | Back-to-back transfers with zero idle cycles, plus write→read pairs to the same address |
| `reset` | Random traffic with a reset asserted in the middle, then a read-back of reset values |
| `random` | 2000 constrained-random transfers |
| `full` | All of the above in a single run (use this one for coverage) |

At the end, every test prints a scoreboard summary (transfers checked, error responses, functional coverage %) and either `TEST PASSED` or `TEST FAILED`.

## 4. Running in Vivado 2022.2 (GUI)

1. **Create Project** → RTL Project → do not add sources yet → pick any part (for example `xc7a35tcpg236-1`).
2. **Add Sources → Add or create design sources** → add `rtl/apb4_slave_mem.sv`.
3. **Add Sources → Add or create simulation sources** → add **only these three files**:
   - `tb/apb_if.sv`
   - `tb/apb_pkg.sv`
   - `tb/tb_top.sv`

   Do **not** add the files in `tb/env/` or `tb/tests/`. `apb_pkg.sv` pulls them in with `` `include ``, so adding them separately compiles them twice and causes errors.
4. **Include path:** Settings → General → Verilog options (`...` button) → *Verilog Include Files Search Paths* → add the `tb` folder.
5. In the *Sources* window, under *Simulation Sources*, right-click `tb_top` → **Set as Top**.
6. Settings → **Simulation** → *Simulation* tab:
   - `xsim.simulate.runtime*` = `all`. The default is only 1000 ns, which ends the test early.
   - `xsim.simulate.xsim.more_options` = `-testplusarg TEST=directed -sv_seed 1`
7. **Run Simulation → Run Behavioral Simulation.** Read the result in the Tcl Console.
8. To run another test, change `TEST=` in step 6 and relaunch the simulation. Change `-sv_seed` to get different random stimulus.

**Waveforms:** add `-testplusarg VCD` to the more_options to also dump `tb_top.vcd`. You can also just add the `dut` signals to the waveform window in the GUI.

### Command line (optional, from a Vivado Tcl shell or cmd with Vivado on PATH)
```
xvlog -sv -i tb rtl/apb4_slave_mem.sv tb/apb_if.sv tb/apb_pkg.sv tb/tb_top.sv
xelab tb_top -s tb_sim -timescale 1ns/1ps
xsim tb_sim -R -testplusarg "TEST=full" -sv_seed 1
```

## 5. Bug hunt (proving the testbench works)

The RTL contains 8 deliberately planted bugs, each disabled by default. Turn one on with a define, rerun the tests and confirm the testbench reports `TEST FAILED`.

**How to enable a bug in the GUI:** Settings → General → Verilog options → *Defines* → add e.g. `BUG_STRB_LANE`. Alternatively, in Settings → Simulation, set `xsim.compile.xvlog.more_options` = `-d BUG_STRB_LANE`. Relaunch the simulation, and remove the define when you're done.

| Define | Planted bug | Should be caught by |
|---|---|---|
| `BUG_STRB_LANE` | PSTRB[3] writes byte lane 2 | strobe, random, full (SB-DATA) |
| `BUG_RO_WRITE` | Writes to read-only region accepted | error, random (SB-ERR) |
| `BUG_PRIV_CHECK` | PPROT[0] ignored | error, random (SB-ERR) |
| `BUG_MISALIGN` | Misaligned address not flagged | error (SB-ERR) |
| `BUG_DECODE` | 0xC0 treated as mapped | directed, error (SB-ERR, MON-P7) |
| `BUG_ERR_WRITE` | Rejected write still changes memory | error (SB-DATA on read-back) |
| `BUG_RO_INIT` | Wrong reset value at 0xA0 | directed, reset (SB-DATA) |
| `BUG_WAIT_HANG` | PREADY stuck low | any test (MON-P6 hang) |

Record your results (which test caught each bug, and the error message) in this table. They make good interview material.

## 6. Resume entry

**APB4 Slave Memory Design & Verification** | SystemVerilog, Vivado
- Designed an APB4 slave memory with byte strobes (PSTRB), LFSR-based wait states and PSLVERR handling for read-only, privileged, unmapped and misaligned accesses
- Built a layered class-based SystemVerilog testbench (generator, driver, monitor, scoreboard) with mailbox communication, a byte-accurate reference model and a 7-rule APB protocol checker
- Wrote 7 tests (directed, strobe, error-injection through inheritance, back-to-back, reset-in-traffic, constrained-random) with functional coverage; detected all 8 planted RTL bugs
