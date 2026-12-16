//==============================================================================
// File        : apb_monitor.sv
// Description : Passive monitor + APB protocol checker.
//   * Samples the bus at every rising edge, rebuilds each completed transfer
//     and sends it to the scoreboard.
//   * Sends a RESET marker when reset is seen, so the scoreboard can reset
//     its reference model.
//   * Checks APB protocol rules on every cycle:
//       P1  PENABLE must not be high while PSEL is low
//       P2  An ACCESS phase must follow a SETUP phase (or a waited ACCESS)
//       P3  SETUP must be followed by ACCESS in the next cycle
//       P4  Control/address/data must be stable from SETUP until PREADY
//       P5  PSTRB must be 0 during read transfers (APB4)
//       P6  PREADY must not stay low longer than MAX_WAIT cycles
//       P7  PREADY / PSLVERR / PRDATA must not be X/Z when a transfer ends
//==============================================================================
class apb_monitor;

  virtual apb_if.MON         vif;
  mailbox #(apb_transaction) mon2sb;

  int unsigned MAX_WAIT = 8;
  int unsigned num_observed;
  int unsigned num_dropped_in_reset;
  bit          hang_detected;

  // Values sampled in the previous cycle
  logic        p_psel, p_penable, p_pready, p_pwrite;
  logic [31:0] p_paddr, p_pwdata;
  logic [3:0]  p_pstrb;
  logic [2:0]  p_pprot;

  function new(virtual apb_if.MON vif, mailbox #(apb_transaction) mon2sb);
    this.vif    = vif;
    this.mon2sb = mon2sb;
  endfunction

  task run();
    apb_transaction tr;
    int unsigned    wait_count = 0;
    bit             in_reset   = 0;

    p_psel = 0; p_penable = 0; p_pready = 1;

    forever begin
      @(posedge vif.PCLK);

      //------------------------------------------------------------------
      // Reset handling
      //------------------------------------------------------------------
      if (vif.PRESETn !== 1'b1) begin
        if (!in_reset) begin
          in_reset = 1;
          tr       = new();
          tr.kind  = KIND_RESET;
          mon2sb.put(tr);
        end
        if (vif.PSEL && vif.PENABLE && vif.PREADY) num_dropped_in_reset++;
        wait_count = 0;
        save_prev();
        continue;
      end
      in_reset = 0;

      //------------------------------------------------------------------
      // Protocol checks
      //------------------------------------------------------------------
      check_protocol(wait_count);

      //------------------------------------------------------------------
      // Transfer capture
      //------------------------------------------------------------------
      if (vif.PSEL && vif.PENABLE) begin
        if (vif.PREADY === 1'b1) begin
          tr             = new();
          tr.op          = apb_op_e'(vif.PWRITE);
          tr.addr        = vif.PADDR;
          tr.wdata       = vif.PWDATA;
          tr.strb        = vif.PSTRB;
          tr.prot        = vif.PPROT;
          tr.rdata       = vif.PRDATA;
          tr.slverr      = vif.PSLVERR;
          tr.wait_cycles = wait_count;
          mon2sb.put(tr);
          num_observed++;
          wait_count = 0;
        end else begin
          wait_count++;
          if (wait_count == MAX_WAIT + 1) begin
            apb_report::error("MON-P6", $sformatf(
              "PREADY low for more than %0d cycles (addr=0x%08h) - slave hang",
              MAX_WAIT, vif.PADDR));
            hang_detected = 1;
          end
        end
      end

      save_prev();
    end
  endtask

  function void check_protocol(int unsigned wait_count);
    bit p_setup  = p_psel && !p_penable;
    bit p_waited = p_psel &&  p_penable && !p_pready;   // access still pending
    bit c_access = vif.PSEL && vif.PENABLE;

    // P1
    if (vif.PENABLE && !vif.PSEL)
      apb_report::error("MON-P1", "PENABLE high while PSEL low");

    // P2
    if (c_access && !(p_setup || p_waited))
      apb_report::error("MON-P2", "ACCESS phase without a preceding SETUP phase");

    // P3
    if (p_setup && !c_access)
      apb_report::error("MON-P3", "SETUP phase not followed by ACCESS phase");

    // P4
    if ((p_setup || p_waited) && c_access) begin
      if (vif.PADDR  !== p_paddr  || vif.PWRITE !== p_pwrite ||
          vif.PSTRB  !== p_pstrb  || vif.PPROT  !== p_pprot  ||
          (vif.PWRITE && vif.PWDATA !== p_pwdata))
        apb_report::error("MON-P4", "Signals changed between SETUP and end of ACCESS");
    end

    // P5
    if (vif.PSEL && !vif.PWRITE && vif.PSTRB !== 4'b0000)
      apb_report::error("MON-P5", $sformatf("PSTRB=%b during a read transfer", vif.PSTRB));

    // P7
    if (c_access && vif.PREADY === 1'b1) begin
      if ($isunknown(vif.PSLVERR) || (!vif.PWRITE && $isunknown(vif.PRDATA)))
        apb_report::error("MON-P7", $sformatf(
          "X/Z on slave outputs at end of transfer (addr=0x%08h PRDATA=%h PSLVERR=%b)",
          vif.PADDR, vif.PRDATA, vif.PSLVERR));
    end
    if (c_access && $isunknown(vif.PREADY))
      apb_report::error("MON-P7", "PREADY is X/Z during ACCESS phase");
  endfunction

  function void save_prev();
    p_psel    = vif.PSEL;
    p_penable = vif.PENABLE;
    p_pready  = vif.PREADY;
    p_pwrite  = vif.PWRITE;
    p_paddr   = vif.PADDR;
    p_pwdata  = vif.PWDATA;
    p_pstrb   = vif.PSTRB;
    p_pprot   = vif.PPROT;
  endfunction

endclass
