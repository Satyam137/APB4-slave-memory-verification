//==============================================================================
// File        : apb_scoreboard.sv
// Description : Reference model + checker.
//   * Keeps a golden copy of the slave memory (byte-accurate, applies PSTRB).
//   * Predicts PSLVERR for every transfer from the address map rules.
//   * Compares read data and error responses with the DUT.
//   * Samples functional coverage for every checked transfer.
//==============================================================================
typedef enum bit [2:0] {REG_RW, REG_PRIV, REG_RO, REG_UNMAPPED, REG_MISALIGNED} apb_region_e;

class apb_scoreboard;

  mailbox #(apb_transaction) mon2sb;

  localparam int NUM_WORDS = 48;
  bit [31:0]     model_mem [NUM_WORDS];

  int unsigned   num_checked, num_writes, num_reads, num_errors_resp, num_resets;

  // ---------------- functional coverage ----------------
  apb_transaction cov_tr;
  apb_region_e    cov_region;

  covergroup apb_cg;
    cp_op     : coverpoint cov_tr.op;
    cp_region : coverpoint cov_region;
    cp_strb   : coverpoint cov_tr.strb iff (cov_tr.op == APB_WRITE) {
                  bins single_byte[] = {4'b0001, 4'b0010, 4'b0100, 4'b1000};
                  bins half_word[]   = {4'b0011, 4'b1100};
                  bins full_word     = {4'b1111};
                  bins others        = default;
                }
    cp_wait   : coverpoint cov_tr.wait_cycles {
                  bins zero = {0}; bins one = {1}; bins two = {2}; bins three = {3};
                }
    cp_err    : coverpoint cov_tr.slverr;
    cp_priv   : coverpoint cov_tr.prot[0];
    x_op_region   : cross cp_op, cp_region;
    x_region_priv : cross cp_region, cp_priv;
  endgroup

  function new(mailbox #(apb_transaction) mon2sb);
    this.mon2sb = mon2sb;
    apb_cg      = new();
    reset_model();
  endfunction

  // Reset values must match the specification (not the RTL!)
  function void reset_model();
    foreach (model_mem[i])
      model_mem[i] = (i >= 32) ? {16'hC0DE, 8'h00, 8'(i)} : 32'h0;
  endfunction

  function apb_region_e get_region(bit [31:0] addr);
    if (addr[1:0] != 2'b00) return REG_MISALIGNED;
    if (addr >= 32'hC0)     return REG_UNMAPPED;
    if (addr >= 32'h80)     return REG_RO;
    if (addr >= 32'h60)     return REG_PRIV;
    return REG_RW;
  endfunction

  function bit expected_error(apb_transaction tr, apb_region_e region);
    case (region)
      REG_MISALIGNED, REG_UNMAPPED : return 1;
      REG_RO                       : return (tr.op == APB_WRITE);
      REG_PRIV                     : return (tr.prot[0] == 1'b0);
      default                      : return 0;
    endcase
  endfunction

  task run();
    apb_transaction tr;
    forever begin
      mon2sb.get(tr);
      if (tr.kind == KIND_RESET) begin
        reset_model();
        num_resets++;
        continue;
      end
      check(tr);
    end
  endtask

  function void check(apb_transaction tr);
    apb_region_e region  = get_region(tr.addr);
    bit          exp_err = expected_error(tr, region);
    int          idx     = tr.addr[7:2];
    bit [31:0]   exp_data;

    num_checked++;

    // 1) Error response
    if (tr.slverr !== exp_err) begin
      apb_report::error("SB-ERR", $sformatf("PSLVERR mismatch: exp=%0b got=%0b | %s",
                        exp_err, tr.slverr, tr.convert2string()));
    end

    if (exp_err) num_errors_resp++;

    // 2) Data
    if (tr.op == APB_WRITE) begin
      num_writes++;
      if (!exp_err) begin
        for (int b = 0; b < 4; b++)
          if (tr.strb[b]) model_mem[idx][b*8 +: 8] = tr.wdata[b*8 +: 8];
      end
    end else begin
      num_reads++;
      exp_data = exp_err ? 32'h0 : model_mem[idx];
      if (tr.rdata !== exp_data)
        apb_report::error("SB-DATA", $sformatf("Read data mismatch: exp=0x%08h got=0x%08h | %s",
                          exp_data, tr.rdata, tr.convert2string()));
    end

    // 3) Coverage
    cov_tr     = tr;
    cov_region = region;
    apb_cg.sample();
  endfunction

  function void report();
    $display("--------------------------------------------------------------");
    $display(" SCOREBOARD SUMMARY");
    $display("   transfers checked : %0d  (writes=%0d reads=%0d)", num_checked, num_writes, num_reads);
    $display("   error responses   : %0d", num_errors_resp);
    $display("   resets seen       : %0d", num_resets);
    $display("   functional cov.   : %0.2f %%", apb_cg.get_inst_coverage());
    $display("--------------------------------------------------------------");
  endfunction

endclass
