//==============================================================================
// File        : apb_sva.sv
// Description : SystemVerilog Assertions (SVA) for the APB4 bus.
//   The same protocol rules P1-P7 that the monitor checks in procedural code
//   are written here as concurrent assertions, plus scenario coverage
//   (SVA sequences) that confirms the interesting bus scenarios happened.
//
//   Assertions (checked on every rising edge of PCLK, disabled during reset)
//     P1  PENABLE must not be high while PSEL is low
//     P2  An ACCESS phase must follow a SETUP phase (or a waited ACCESS)
//     P3  SETUP must be followed by ACCESS in the next cycle
//     P4  Control/address/data must be stable during ACCESS
//     P5  PSTRB must be 0 during read transfers
//     P6  PREADY must go high within MAX_WAIT cycles of ACCESS starting
//     P7  PREADY / PSLVERR / PRDATA must not be X/Z
//
//   A failing assertion is reported through apb_report, so it is counted in
//   the final TEST PASSED / TEST FAILED result like any other error.
//==============================================================================
module apb_sva #(
  parameter int MAX_WAIT = 8
)(
  input logic        PCLK,
  input logic        PRESETn,
  input logic        PSEL,
  input logic        PENABLE,
  input logic        PWRITE,
  input logic [31:0] PADDR,
  input logic [31:0] PWDATA,
  input logic [3:0]  PSTRB,
  input logic [2:0]  PPROT,
  input logic [31:0] PRDATA,
  input logic        PREADY,
  input logic        PSLVERR
);

  import apb_pkg::*;

  // Bus phases, used to make the properties easier to read
  wire setup_ph  = PSEL && !PENABLE;
  wire access_ph = PSEL &&  PENABLE;
  wire xfer_end  = PSEL &&  PENABLE && PREADY;

  //----------------------------------------------------------------------------
  // Properties: sampled on every rising edge, switched off while in reset
  //   a |-> b : if a is true in this cycle, b must be true in the SAME cycle
  //   a |=> b : if a is true in this cycle, b must be true in the NEXT cycle
  //----------------------------------------------------------------------------
  // P1: PENABLE only together with PSEL
  property p1_enable_needs_sel;
    @(posedge PCLK) disable iff (!PRESETn)
      PENABLE |-> PSEL;
  endproperty

  // P2: in ACCESS, the previous cycle was SETUP or an ACCESS with PREADY low
  property p2_access_after_setup;
    @(posedge PCLK) disable iff (!PRESETn)
      access_ph |-> $past(setup_ph) || $past(access_ph && !PREADY);
  endproperty

  // P3: SETUP lasts exactly one cycle and is followed by ACCESS
  property p3_setup_then_access;
    @(posedge PCLK) disable iff (!PRESETn)
      setup_ph |=> access_ph;
  endproperty

  // P4: nothing the master drives may change during ACCESS
  //     (PWDATA only matters for writes)
  property p4_stable_in_access;
    @(posedge PCLK) disable iff (!PRESETn)
      access_ph |-> $stable(PADDR) && $stable(PWRITE) && $stable(PSTRB) &&
                    $stable(PPROT) && (!PWRITE || $stable(PWDATA));
  endproperty

  // P5: no byte strobes on a read
  property p5_no_strobe_on_read;
    @(posedge PCLK) disable iff (!PRESETn)
      (PSEL && !PWRITE) |-> (PSTRB == 4'b0000);
  endproperty

  // P6: once ACCESS starts, PREADY must be high within MAX_WAIT extra cycles
  //     (PENABLE always drops between transfers, so $rose marks each new ACCESS)
  property p6_no_hang;
    @(posedge PCLK) disable iff (!PRESETn)
      $rose(PENABLE) |-> ##[0:MAX_WAIT] PREADY;
  endproperty

  // P7: slave outputs must be known
  property p7a_pready_known;
    @(posedge PCLK) disable iff (!PRESETn)
      access_ph |-> !$isunknown(PREADY);
  endproperty

  property p7b_outputs_known_at_end;
    @(posedge PCLK) disable iff (!PRESETn)
      xfer_end |-> !$isunknown(PSLVERR) && (PWRITE || !$isunknown(PRDATA));
  endproperty

  //----------------------------------------------------------------------------
  // Assertions: a failure is reported through apb_report
  //----------------------------------------------------------------------------
  a_p1: assert property (p1_enable_needs_sel)
    else apb_report::error("SVA-P1", "PENABLE high while PSEL low");

  a_p2: assert property (p2_access_after_setup)
    else apb_report::error("SVA-P2", "ACCESS phase without a preceding SETUP phase");

  a_p3: assert property (p3_setup_then_access)
    else apb_report::error("SVA-P3", "SETUP phase not followed by ACCESS phase");

  a_p4: assert property (p4_stable_in_access)
    else apb_report::error("SVA-P4", "Address/control/data changed during ACCESS");

  a_p5: assert property (p5_no_strobe_on_read)
    else apb_report::error("SVA-P5", "PSTRB not zero during a read");

  a_p6: assert property (p6_no_hang)
    else apb_report::error("SVA-P6", $sformatf(
           "PREADY did not go high within %0d cycles - slave hang", MAX_WAIT));

  a_p7a: assert property (p7a_pready_known)
    else apb_report::error("SVA-P7", "PREADY is X/Z during ACCESS");

  a_p7b: assert property (p7b_outputs_known_at_end)
    else apb_report::error("SVA-P7", "PSLVERR or PRDATA is X/Z at end of transfer");

  //----------------------------------------------------------------------------
  // Scenario coverage: prove the interesting bus scenarios really happened
  //
  // Each scenario is a SVA sequence. On Questa/VCS this would simply be
  //     cover property (@(posedge PCLK) s_wr_3_wait);
  // but the Vivado 2022.2 simulator ignores "cover property". So each one is
  // written as an assertion that can never fail:
  //     assert property ((not hit yet) ##0 sequence |-> 1'b1)  hit_time = $time;
  // The pass action only runs when the sequence really matched, and it
  // records the time of the first hit. The "not hit yet" guard stops the
  // check after that, because xsim prints a line every time an action runs.
  //----------------------------------------------------------------------------
  // Write / read that finishes in the first ACCESS cycle (no wait state)
  sequence s_wr_no_wait;  setup_ph &&  PWRITE ##1 xfer_end;  endsequence
  sequence s_rd_no_wait;  setup_ph && !PWRITE ##1 xfer_end;  endsequence

  // Write / read with the longest wait the slave can insert (3 cycles)
  sequence s_wr_3_wait;
    setup_ph &&  PWRITE ##1 !PREADY ##1 !PREADY ##1 !PREADY ##1 xfer_end;
  endsequence
  sequence s_rd_3_wait;
    setup_ph && !PWRITE ##1 !PREADY ##1 !PREADY ##1 !PREADY ##1 xfer_end;
  endsequence

  // Error response from the slave
  sequence s_err_resp;    xfer_end && PSLVERR;               endsequence

  // Back-to-back: a new SETUP right after a transfer ends (no idle cycle)
  sequence s_b2b;         xfer_end ##1 setup_ph;             endsequence

  // Reset asserted while the bus is busy
  sequence s_reset_busy;  (PSEL && PRESETn) ##1 !PRESETn;    endsequence

  // Time of the first hit of each scenario (0 = not hit yet)
  time t_wr_no_wait = 0, t_rd_no_wait = 0, t_wr_3_wait = 0, t_rd_3_wait = 0;
  time t_err_resp   = 0, t_b2b        = 0, t_reset_busy = 0;

  c_wr_no_wait: assert property (@(posedge PCLK) disable iff (!PRESETn)
                  (t_wr_no_wait == 0) ##0 s_wr_no_wait |-> 1'b1) t_wr_no_wait = $time;
  c_rd_no_wait: assert property (@(posedge PCLK) disable iff (!PRESETn)
                  (t_rd_no_wait == 0) ##0 s_rd_no_wait |-> 1'b1) t_rd_no_wait = $time;
  c_wr_3_wait:  assert property (@(posedge PCLK) disable iff (!PRESETn)
                  (t_wr_3_wait  == 0) ##0 s_wr_3_wait  |-> 1'b1) t_wr_3_wait  = $time;
  c_rd_3_wait:  assert property (@(posedge PCLK) disable iff (!PRESETn)
                  (t_rd_3_wait  == 0) ##0 s_rd_3_wait  |-> 1'b1) t_rd_3_wait  = $time;
  c_err_resp:   assert property (@(posedge PCLK) disable iff (!PRESETn)
                  (t_err_resp   == 0) ##0 s_err_resp   |-> 1'b1) t_err_resp   = $time;
  c_b2b:        assert property (@(posedge PCLK) disable iff (!PRESETn)
                  (t_b2b        == 0) ##0 s_b2b        |-> 1'b1) t_b2b        = $time;
  // no disable iff here on purpose: this scenario is about reset itself
  c_reset_busy: assert property (@(posedge PCLK)
                  (t_reset_busy == 0) ##0 s_reset_busy |-> 1'b1) t_reset_busy = $time;

  function automatic string hit(time t);
    return (t == 0) ? "NOT HIT" : $sformatf("HIT  (first at %0t)", t);
  endfunction

  // Printed at the very end of the simulation
  final begin
    $display("--------------------------------------------------------------");
    $display(" SVA SCENARIO COVERAGE");
    $display("   write, 0 wait     : %s", hit(t_wr_no_wait));
    $display("   read,  0 wait     : %s", hit(t_rd_no_wait));
    $display("   write, 3 waits    : %s", hit(t_wr_3_wait));
    $display("   read,  3 waits    : %s", hit(t_rd_3_wait));
    $display("   error response    : %s", hit(t_err_resp));
    $display("   back-to-back      : %s", hit(t_b2b));
    $display("   reset while busy  : %s  (only in the reset test)", hit(t_reset_busy));
    $display("--------------------------------------------------------------");
  end

endmodule
