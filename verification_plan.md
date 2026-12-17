# Verification Plan – APB4 Slave Memory

This document lists what the design must do, how each behaviour is checked,
which test exercises it and which coverage point measures it.
Code references are to files in this repository.

---

## 1. Design summary

| Item | Value |
|------|-------|
| DUT | `rtl/apb4_slave_mem.sv` |
| Protocol | AMBA APB4 (slave side) |
| Data width | 32 bits (4 byte lanes) |
| Address width | 32 bits, byte addressed, word aligned |
| Storage | 48 words (`PADDR[7:2]` selects the word) |
| Wait states | 0–3 cycles per transfer, from an internal 4-bit LFSR |
| Reset | `PRESETn`, active low, asynchronous |

### Address map

| Address range | Words | Region | Access rule |
|---------------|-------|--------|-------------|
| `0x00 – 0x5F` | 0–23  | Read/write | Any access allowed |
| `0x60 – 0x7F` | 24–31 | Privileged | Needs `PPROT[0] = 1`, otherwise error |
| `0x80 – 0xBF` | 32–47 | Read-only | Reads allowed, writes give error. Reset value `0xC0DE00nn` (`nn` = word index) |
| `0xC0` and above | – | Unmapped | Every access gives error |

---

## 2. Signal list

| Signal | Dir (DUT) | Width | Description |
|--------|-----------|-------|-------------|
| `PCLK`    | in  | 1  | Clock. All signals sampled on the rising edge |
| `PRESETn` | in  | 1  | Active-low reset. Clears RW/privileged words to 0 and reloads the read-only words |
| `PSEL`    | in  | 1  | Slave selected. High for the whole transfer |
| `PENABLE` | in  | 1  | Low in the SETUP cycle, high in the ACCESS cycle(s) |
| `PWRITE`  | in  | 1  | 1 = write, 0 = read |
| `PADDR`   | in  | 32 | Byte address of the transfer |
| `PWDATA`  | in  | 32 | Write data |
| `PSTRB`   | in  | 4  | Byte-lane enables for writes (bit *n* → `PWDATA[8n+7:8n]`). Must be 0 for reads |
| `PPROT`   | in  | 3  | Protection type. Only `PPROT[0]` (privileged) is used by this design |
| `PRDATA`  | out | 32 | Read data, valid in the last ACCESS cycle. 0 when the read is an error |
| `PREADY`  | out | 1  | Low = slave adds a wait state. Transfer ends when `PREADY = 1` in ACCESS |
| `PSLVERR` | out | 1  | Error response, valid in the last ACCESS cycle |

### Transfer sequence

```
         SETUP        ACCESS (wait)   ACCESS (done)
PSEL     ‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾
PENABLE  ____________‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾
PREADY   xxxxxxxxxxxx_______________‾‾‾‾‾‾‾‾‾‾‾‾‾
PADDR    <================ stable =============>
PRDATA/PSLVERR                      <  valid  >
```

---

## 3. Features and checks

Each feature has an ID. The "How it is checked" column names the checker in
the testbench that reports a failure.

| ID | Feature | Expected behaviour | How it is checked |
|----|---------|--------------------|-------------------|
| F1  | Basic write/read | Data written to a legal address is read back unchanged | Scoreboard `SB-DATA` (reference memory model) |
| F2  | Byte strobes | Only lanes with `PSTRB[n] = 1` are written, the other lanes keep their old value | Scoreboard `SB-DATA` (model applies `PSTRB` byte by byte) |
| F3  | Reset values | After reset: words 0–31 = 0, words 32–47 = `0xC0DE00nn` | Scoreboard `SB-DATA` (model reloads on reset) |
| F4  | Read-only region | Write to `0x80–0xBF` → `PSLVERR = 1`, memory unchanged | Scoreboard `SB-ERR` + later read `SB-DATA` |
| F5  | Privileged region | Access to `0x60–0x7F` with `PPROT[0] = 0` → `PSLVERR = 1` | Scoreboard `SB-ERR` |
| F6  | Unmapped addresses | Any access at `0xC0` or above → `PSLVERR = 1` | Scoreboard `SB-ERR` |
| F7  | Misaligned addresses | `PADDR[1:0] != 0` → `PSLVERR = 1` | Scoreboard `SB-ERR` |
| F8  | Errored write | An errored write must not change memory | Scoreboard `SB-DATA` on read-back after error traffic |
| F9  | Errored read | An errored read returns `PRDATA = 0` | Scoreboard `SB-DATA` |
| F10 | Wait states | Slave may hold `PREADY` low for 0–3 cycles, then must finish | Monitor `MON-P6` (timeout after 8 cycles) |
| F11 | Signal stability | Address, control and write data stay stable from SETUP to the end of ACCESS | Monitor `MON-P4` |
| F12 | Phase order | SETUP is always followed by ACCESS; ACCESS only after SETUP; `PENABLE` never high without `PSEL` | Monitor `MON-P1`, `MON-P2`, `MON-P3` |
| F13 | Read strobes | `PSTRB = 0` during reads | Monitor `MON-P5` |
| F14 | No unknown outputs | `PREADY`, `PSLVERR`, `PRDATA` are never X/Z at the end of a transfer | Monitor `MON-P7` |
| F15 | Back-to-back transfers | Transfers with no idle cycles between them work correctly | Scoreboard `SB-DATA` / `SB-ERR` + monitor checks |
| F16 | Reset during traffic | Reset in the middle of a transfer stream restores reset values; traffic after reset works | Scoreboard (model reset on the monitor's reset marker) |

### Monitor protocol checks (`tb/env/apb_monitor.sv`)

| Check | Rule |
|-------|------|
| P1 | `PENABLE` must not be high while `PSEL` is low |
| P2 | An ACCESS phase must follow a SETUP phase (or a waited ACCESS) |
| P3 | SETUP must be followed by ACCESS in the next cycle |
| P4 | Address, control and write data must stay stable from SETUP until `PREADY` |
| P5 | `PSTRB` must be 0 during reads |
| P6 | `PREADY` must not stay low for more than 8 cycles |
| P7 | `PREADY`, `PSLVERR`, `PRDATA` must not be X/Z when a transfer ends |

---

## 4. Test plan

Tests are in `tb/tests/apb_tests.sv` and are chosen with `+TEST=<name>`.

| Test | Stimulus | Features targeted |
|------|----------|-------------------|
| `directed` | Read the whole map after reset; write a unique pattern to every writable word and read all back; write + read the first/last word of each region and addresses beyond the map | F1, F3, F4, F6, F9 |
| `strobe` | All 16 `PSTRB` values on one RW word and one privileged word: clear, partial write, read back | F2 |
| `error` | Fill writable memory with known data; 100 random transfers each of misaligned, unmapped, read-only write, unprivileged; read the whole map back | F4–F9 |
| `b2b` | 500 random legal transfers with zero idle cycles, then write→read pairs to the same address | F1, F15 |
| `random` | 2000 constrained-random transfers over all regions, mixed strobes, protection and idle gaps | F1–F7, F9, F10 |
| `reset` | 400 random transfers with reset asserted halfway; read the whole map after reset | F3, F16 |
| `full` | `directed` + `strobe` + `error` (50 each) + `b2b` (300) + `random` (1500) in one run | All except F16 |

The monitor checks (F10–F14) run in **every** test, on every clock cycle.

### Error injection through constraints

Error cases are created by child transaction classes that override a parent
constraint (`tb/env/apb_transaction.sv`):

| Class | Constraint change | Expected result |
|-------|-------------------|-----------------|
| `apb_misaligned_txn` | `addr[1:0] != 0` | `PSLVERR = 1` |
| `apb_unmapped_txn`   | `addr >= 0xC0` | `PSLVERR = 1` |
| `apb_ro_write_txn`   | write to `0x80–0xBC` | `PSLVERR = 1`, memory unchanged |
| `apb_unpriv_txn`     | `0x60–0x7C` with `PPROT[0] = 0` | `PSLVERR = 1` |
| `apb_b2b_txn`        | `idle_cycles = 0`, legal addresses only | normal response |

---

## 5. Coverage plan

Covergroup `apb_cg` in `tb/env/apb_scoreboard.sv`, sampled once per checked transfer.

| Coverpoint / cross | Bins | Features measured |
|--------------------|------|-------------------|
| `cp_op` | read, write | F1 |
| `cp_region` | RW, privileged, read-only, unmapped, misaligned | F4–F7 |
| `cp_strb` (writes only) | each single byte, lower half, upper half, full word, others | F2 |
| `cp_wait` | 0, 1, 2, 3 wait cycles | F10 |
| `cp_err` | `PSLVERR` 0, 1 | F4–F9 |
| `cp_priv` | `PPROT[0]` 0, 1 | F5 |
| `x_op_region` | every operation in every region | F4, F6, F7, F9 |
| `x_region_priv` | every region with and without privilege | F5 |

---

## 6. Bug injection (checking the testbench)

To prove the checks work, 8 bugs can be switched on in the RTL with a compile
define. Each bug must make at least one test fail.

| Define | Bug | Feature broken | Expected checker |
|--------|-----|----------------|------------------|
| `BUG_STRB_LANE`  | `PSTRB[3]` writes byte lane 2 instead of lane 3 | F2 | `SB-DATA` |
| `BUG_RO_WRITE`   | Writes to the read-only region are accepted | F4 | `SB-ERR`, `SB-DATA` |
| `BUG_PRIV_CHECK` | `PPROT[0]` ignored for the privileged region | F5 | `SB-ERR` |
| `BUG_MISALIGN`   | Misaligned addresses not flagged | F7 | `SB-ERR` |
| `BUG_DECODE`     | `0xC0` treated as mapped (off by one word) | F6 | `SB-ERR` |
| `BUG_ERR_WRITE`  | An errored write still updates memory | F8 | `SB-DATA` |
| `BUG_RO_INIT`    | Read-only word 40 has a wrong reset value | F3 | `SB-DATA` |
| `BUG_WAIT_HANG`  | A wait count of 3 never ends (`PREADY` stuck low) | F10 | `MON-P6` |

---

## 7. Completion criteria

Verification is complete when all of the following hold:

1. Every test in section 4 ends with `TEST PASSED` on the clean design.
2. Functional coverage of `apb_cg` is 100% in the `full` test.
3. Every bug in section 6 produces `TEST FAILED`.
4. No monitor protocol errors (P1–P7) are reported on the clean design.

Results are recorded in [README.md](README.md#4-results).
