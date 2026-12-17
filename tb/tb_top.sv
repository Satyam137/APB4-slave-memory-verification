//==============================================================================
// File        : tb_top.sv
// Description : Top-level testbench module.
//   * Generates the clock, instantiates the interface, the DUT and the
//     SVA checker module (apb_sva)
//   * Selects the test with the plusarg  +TEST=<name>   (default: random)
//     names: random | directed | strobe | error | b2b | reset | full
//==============================================================================
`timescale 1ns/1ps

module tb_top;

  import apb_pkg::*;

  logic PCLK = 0;
  always #5 PCLK = ~PCLK;            // 100 MHz

  apb_if apb (PCLK);

  apb4_slave_mem #(.RANDOM_WAIT(1'b1)) dut (
    .PCLK    (apb.PCLK),
    .PRESETn (apb.PRESETn),
    .PSEL    (apb.PSEL),
    .PENABLE (apb.PENABLE),
    .PWRITE  (apb.PWRITE),
    .PADDR   (apb.PADDR),
    .PWDATA  (apb.PWDATA),
    .PSTRB   (apb.PSTRB),
    .PPROT   (apb.PPROT),
    .PRDATA  (apb.PRDATA),
    .PREADY  (apb.PREADY),
    .PSLVERR (apb.PSLVERR)
  );

  // SVA protocol assertions + cover properties, watching the same bus
  apb_sva #(.MAX_WAIT(8)) sva (
    .PCLK    (apb.PCLK),
    .PRESETn (apb.PRESETn),
    .PSEL    (apb.PSEL),
    .PENABLE (apb.PENABLE),
    .PWRITE  (apb.PWRITE),
    .PADDR   (apb.PADDR),
    .PWDATA  (apb.PWDATA),
    .PSTRB   (apb.PSTRB),
    .PPROT   (apb.PPROT),
    .PRDATA  (apb.PRDATA),
    .PREADY  (apb.PREADY),
    .PSLVERR (apb.PSLVERR)
  );

  initial begin : main
    automatic apb_base_test test;
    automatic string        test_name;

    if (!$value$plusargs("TEST=%s", test_name)) test_name = "random";

    case (test_name)
      "random"   : begin automatic apb_random_test   t = new(apb); test = t; end
      "directed" : begin automatic apb_directed_test t = new(apb); test = t; end
      "strobe"   : begin automatic apb_strobe_test   t = new(apb); test = t; end
      "error"    : begin automatic apb_error_test    t = new(apb); test = t; end
      "b2b"      : begin automatic apb_b2b_test      t = new(apb); test = t; end
      "reset"    : begin automatic apb_reset_test    t = new(apb); test = t; end
      "full"     : begin automatic apb_full_test     t = new(apb); test = t; end
      default    : $fatal(1, "Unknown test '%s'", test_name);
    endcase

    test.run();
    $finish;
  end

  // Waveform dump (open tb_top.vcd, or use the xsim waveform database)
  initial begin
    if ($test$plusargs("VCD")) begin
      $dumpfile("tb_top.vcd");
      $dumpvars(0, tb_top);
    end
  end

endmodule
