//==============================================================================
// File        : apb4_slave_mem.sv
// Description : AMBA APB4 slave with a small word-addressed memory.
//
// Features
//   * APB4 protocol: PSEL / PENABLE / PREADY handshake, PSTRB byte strobes,
//     PPROT protection bits, PSLVERR error response
//   * Pseudo-random wait states (0..3 cycles) from an internal LFSR
//     (can be disabled with RANDOM_WAIT = 0)
//   * Address map (byte addresses, word aligned):
//       0x00 - 0x5F : RW region          (words  0..23)
//       0x60 - 0x7F : Privileged RW      (words 24..31) - needs PPROT[0] = 1
//       0x80 - 0xBF : Read-only region   (words 32..47) - preloaded at reset
//       0xC0 +      : Unmapped           -> PSLVERR
//   * Error (PSLVERR = 1) on:
//       - misaligned address (PADDR[1:0] != 0)
//       - unmapped address
//       - write to the read-only region
//       - unprivileged access (PPROT[0] = 0) to the privileged region
//     An errored write never modifies memory; an errored read returns 0.
//
// Bug injection (for verification demo) - compile with +define+<BUG_NAME>
//   BUG_STRB_LANE  : PSTRB[3] writes byte lane 2 instead of lane 3
//   BUG_RO_WRITE   : writes to the read-only region are accepted
//   BUG_PRIV_CHECK : PPROT[0] is ignored for the privileged region
//   BUG_MISALIGN   : misaligned addresses are not flagged
//   BUG_DECODE     : unmapped boundary off by one word (0xC0 treated as mapped)
//   BUG_ERR_WRITE  : an errored write still updates memory
//   BUG_RO_INIT    : read-only word 40 preloaded with a wrong value
//   BUG_WAIT_HANG  : a wait count of 3 never decrements (PREADY stuck low)
//==============================================================================
module apb4_slave_mem #(
  parameter int ADDR_WIDTH  = 32,
  parameter int DATA_WIDTH  = 32,
  parameter bit RANDOM_WAIT = 1'b1
)(
  input  logic                    PCLK,
  input  logic                    PRESETn,
  input  logic                    PSEL,
  input  logic                    PENABLE,
  input  logic                    PWRITE,
  input  logic [ADDR_WIDTH-1:0]   PADDR,
  input  logic [DATA_WIDTH-1:0]   PWDATA,
  input  logic [DATA_WIDTH/8-1:0] PSTRB,
  input  logic [2:0]              PPROT,
  output logic [DATA_WIDTH-1:0]   PRDATA,
  output logic                    PREADY,
  output logic                    PSLVERR
);

  //----------------------------------------------------------------------------
  // Address map
  //----------------------------------------------------------------------------
  localparam logic [ADDR_WIDTH-1:0] PRIV_BASE = 'h60;
  localparam logic [ADDR_WIDTH-1:0] RO_BASE   = 'h80;
`ifdef BUG_DECODE
  localparam logic [ADDR_WIDTH-1:0] MAP_END   = 'hC4;   // BUG: one word too far
`else
  localparam logic [ADDR_WIDTH-1:0] MAP_END   = 'hC0;   // first unmapped address
`endif
  localparam int NUM_WORDS = 48;                       // 0x00 .. 0xBF

  logic [DATA_WIDTH-1:0] mem [0:NUM_WORDS-1];

  //----------------------------------------------------------------------------
  // Phase decode
  //----------------------------------------------------------------------------
  wire setup_phase  = PSEL & ~PENABLE;
  wire access_phase = PSEL &  PENABLE;
  wire transfer_end = access_phase & PREADY;           // transfer completes this edge

  wire [5:0] word_idx = PADDR[7:2];

  //----------------------------------------------------------------------------
  // Error decode
  //----------------------------------------------------------------------------
  logic misaligned, unmapped, ro_region, priv_region, access_err;

  always_comb begin
`ifdef BUG_MISALIGN
    misaligned  = 1'b0;
`else
    misaligned  = (PADDR[1:0] != 2'b00);
`endif
    unmapped    = (PADDR >= MAP_END);
    ro_region   = (PADDR >= RO_BASE)   && (PADDR < MAP_END);
    priv_region = (PADDR >= PRIV_BASE) && (PADDR < RO_BASE);

    access_err  = misaligned | unmapped;
`ifndef BUG_RO_WRITE
    if (PWRITE && ro_region)                access_err = 1'b1;
`endif
`ifndef BUG_PRIV_CHECK
    if (priv_region && !PPROT[0])           access_err = 1'b1;
`endif
  end

  //----------------------------------------------------------------------------
  // Wait-state generator (4-bit maximal-length LFSR)
  //----------------------------------------------------------------------------
  logic [3:0] lfsr;
  logic [1:0] wait_cnt;

  always_ff @(posedge PCLK or negedge PRESETn) begin
    if (!PRESETn) begin
      lfsr     <= 4'b1001;
      wait_cnt <= '0;
    end else begin
      if (setup_phase) begin
        wait_cnt <= RANDOM_WAIT ? lfsr[1:0] : 2'd0;
        lfsr     <= {lfsr[2:0], lfsr[3] ^ lfsr[2]};
      end else if (access_phase && wait_cnt != 0) begin
`ifdef BUG_WAIT_HANG
        if (wait_cnt != 2'd3) wait_cnt <= wait_cnt - 1'b1;   // BUG: 3 never decrements
`else
        wait_cnt <= wait_cnt - 1'b1;
`endif
      end
    end
  end

  assign PREADY  = (wait_cnt == 0);
  assign PSLVERR = transfer_end & access_err;

  //----------------------------------------------------------------------------
  // Memory write (byte-lane strobes) and reset preload
  //----------------------------------------------------------------------------
  function automatic logic [DATA_WIDTH-1:0] ro_init_value(int idx);
`ifdef BUG_RO_INIT
    if (idx == 40) return 32'hDEAD_BEEF;                    // BUG: wrong preload
`endif
    return {16'hC0DE, 8'h00, 8'(idx)};
  endfunction

  wire do_write = transfer_end & PWRITE
`ifndef BUG_ERR_WRITE
                  & ~access_err
`else
                  & ~(misaligned | unmapped)                // BUG: ignores RO/priv errors
`endif
                  ;

  always_ff @(posedge PCLK or negedge PRESETn) begin
    if (!PRESETn) begin
      for (int i = 0; i < NUM_WORDS; i++)
        mem[i] <= (i >= 32) ? ro_init_value(i) : '0;
    end else if (do_write) begin
      for (int b = 0; b < DATA_WIDTH/8; b++) begin
`ifdef BUG_STRB_LANE
        if (b == 3) begin
          if (PSTRB[3]) mem[word_idx][23:16] <= PWDATA[31:24]; // BUG: wrong lane
        end else
`endif
        if (PSTRB[b]) mem[word_idx][b*8 +: 8] <= PWDATA[b*8 +: 8];
      end
    end
  end

  //----------------------------------------------------------------------------
  // Read data (valid in the last cycle of a read transfer)
  //----------------------------------------------------------------------------
  always_comb begin
    if (transfer_end && !PWRITE && !access_err)
      PRDATA = mem[word_idx];
    else
      PRDATA = '0;
  end

endmodule
