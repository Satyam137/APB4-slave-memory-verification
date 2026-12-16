//==============================================================================
// File        : apb_transaction.sv
// Description : One APB transfer (request fields + response fields).
//               Derived classes override constraints to inject errors.
//==============================================================================
typedef enum bit {APB_READ = 1'b0, APB_WRITE = 1'b1} apb_op_e;
typedef enum bit [1:0] {KIND_XFER, KIND_RESET} apb_kind_e;

class apb_transaction;

  // ---------------- request (randomized) ----------------
  rand apb_op_e       op;
  rand bit [31:0]     addr;
  rand bit [31:0]     wdata;
  rand bit [3:0]      strb;
  rand bit [2:0]      prot;
  rand int unsigned   idle_cycles;    // idle cycles before this transfer

  // ---------------- response (filled by monitor) --------
  bit [31:0]          rdata;
  bit                 slverr;
  int unsigned        wait_cycles;    // PREADY-low cycles observed
  apb_kind_e          kind = KIND_XFER;

  static int unsigned id_count;
  int unsigned        id;

  function new();
    id = id_count++;
  endfunction

  //----------------------------------------------------------------------------
  // Constraints
  //----------------------------------------------------------------------------
  constraint c_op    { op dist {APB_WRITE := 50, APB_READ := 50}; }

  // Mostly legal addresses, some RO / unmapped to exercise error paths.
  // Two steps: first pick a region with dist, then pick an address inside it
  // (implication). "solve before" makes the region choice follow the weights;
  // without it the solver favours the huge far-unmapped range (~4 billion
  // addresses vs 24 for RW) and almost every random transfer is an error.
  rand bit [2:0]      addr_sel;   // 0=RW 1=PRIV 2=RO 3=unmapped near 4=unmapped far

  constraint c_addr_sel { addr_sel inside {[0:4]};
                          addr_sel dist {0 := 50, 1 := 15, 2 := 20, 3 := 10, 4 := 5}; }

  constraint c_addr  { solve addr_sel before addr;
                       (addr_sel == 0) -> addr inside {[32'h0000_0000 : 32'h0000_005C]};
                       (addr_sel == 1) -> addr inside {[32'h0000_0060 : 32'h0000_007C]};
                       (addr_sel == 2) -> addr inside {[32'h0000_0080 : 32'h0000_00BC]};
                       (addr_sel == 3) -> addr inside {[32'h0000_00C0 : 32'h0000_00FC]};
                       (addr_sel == 4) -> addr inside {[32'h0000_0100 : 32'hFFFF_FFFC]}; }

  constraint c_align { addr[1:0] == 2'b00; }

  // APB4 rule: PSTRB must be 0 for reads. Writes mostly full-word.
  constraint c_strb  { if (op == APB_READ) strb == 4'b0000;
                       else strb dist {4'b1111 := 60, [4'b0001 : 4'b1110] :/ 40}; }

  constraint c_prot  { prot[0] dist {1'b1 := 75, 1'b0 := 25}; }

  constraint c_idle  { idle_cycles dist {0 := 60, [1:3] :/ 40}; }

  //----------------------------------------------------------------------------
  // Utility methods
  //----------------------------------------------------------------------------
  // Deep copy: generator sends a copy so each mailbox entry is independent
  virtual function apb_transaction copy();
    apb_transaction t = new();
    t.op          = op;
    t.addr        = addr;
    t.wdata       = wdata;
    t.strb        = strb;
    t.prot        = prot;
    t.idle_cycles = idle_cycles;
    t.rdata       = rdata;
    t.slverr      = slverr;
    t.wait_cycles = wait_cycles;
    t.kind        = kind;
    return t;
  endfunction

  virtual function string convert2string();
    if (kind == KIND_RESET) return "RESET";
    return $sformatf("%s addr=0x%08h %s=0x%08h strb=%b prot=%b err=%0b wait=%0d",
                     (op == APB_WRITE) ? "WR" : "RD", addr,
                     (op == APB_WRITE) ? "wdata" : "rdata",
                     (op == APB_WRITE) ? wdata : rdata,
                     strb, prot, slverr, wait_cycles);
  endfunction

endclass

//==============================================================================
// Error-injection transactions: same name constraint in a child class
// REPLACES the parent constraint (inheritance-based error injection).
//==============================================================================

// Misaligned address -> expect PSLVERR
class apb_misaligned_txn extends apb_transaction;
  constraint c_align { addr[1:0] != 2'b00; }
  constraint c_addr  { addr inside {[32'h0 : 32'hBF]}; }
endclass

// Unmapped address -> expect PSLVERR
class apb_unmapped_txn extends apb_transaction;
  constraint c_addr  { addr dist { [32'h0000_00C0 : 32'h0000_00FC] :/ 70,
                                   [32'h0000_0100 : 32'hFFFF_FFFC] :/ 30 }; }
endclass

// Write to read-only region -> expect PSLVERR, memory unchanged
class apb_ro_write_txn extends apb_transaction;
  constraint c_op    { op == APB_WRITE; }
  constraint c_addr  { addr inside {[32'h80 : 32'hBC]}; }
endclass

// Unprivileged access to the privileged region -> expect PSLVERR
class apb_unpriv_txn extends apb_transaction;
  constraint c_addr  { addr inside {[32'h60 : 32'h7C]}; }
  constraint c_prot  { prot[0] == 1'b0; }
endclass

// Back-to-back legal traffic with no idle cycles
class apb_b2b_txn extends apb_transaction;
  constraint c_idle  { idle_cycles == 0; }
  constraint c_addr  { addr inside {[32'h0 : 32'h7C]}; }
  constraint c_prot  { prot[0] == 1'b1; }
endclass
