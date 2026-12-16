//==============================================================================
// File        : apb_if.sv
// Description : APB4 interface shared by the DUT and the class-based testbench.
//               Modports restrict signal directions for each user.
//==============================================================================
interface apb_if (input logic PCLK);

  logic        PRESETn;
  logic        PSEL;
  logic        PENABLE;
  logic        PWRITE;
  logic [31:0] PADDR;
  logic [31:0] PWDATA;
  logic [3:0]  PSTRB;
  logic [2:0]  PPROT;
  logic [31:0] PRDATA;
  logic        PREADY;
  logic        PSLVERR;

  // Design under test: slave side
  modport DUT (input  PCLK, PRESETn, PSEL, PENABLE, PWRITE, PADDR, PWDATA, PSTRB, PPROT,
               output PRDATA, PREADY, PSLVERR);

  // Driver: acts as the APB master
  modport DRV (input  PCLK, PRDATA, PREADY, PSLVERR,
               output PRESETn, PSEL, PENABLE, PWRITE, PADDR, PWDATA, PSTRB, PPROT);

  // Monitor: passive, only observes
  modport MON (input  PCLK, PRESETn, PSEL, PENABLE, PWRITE, PADDR, PWDATA, PSTRB, PPROT,
                      PRDATA, PREADY, PSLVERR);

endinterface
