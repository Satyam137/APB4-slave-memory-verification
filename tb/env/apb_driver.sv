//==============================================================================
// File        : apb_driver.sv
// Description : APB master BFM. Converts transactions into pin activity:
//               IDLE -> SETUP (PSEL=1, PENABLE=0) -> ACCESS (PENABLE=1)
//               -> wait for PREADY -> done.
//==============================================================================
class apb_driver;

  virtual apb_if.DRV         vif;
  mailbox #(apb_transaction) gen2drv;
  bit                        busy;
  int unsigned               num_driven;

  function new(virtual apb_if.DRV vif, mailbox #(apb_transaction) gen2drv);
    this.vif     = vif;
    this.gen2drv = gen2drv;
  endfunction

  // Put the bus in a known idle state
  task bus_idle();
    vif.PSEL    <= 1'b0;
    vif.PENABLE <= 1'b0;
    vif.PWRITE  <= 1'b0;
    vif.PADDR   <= '0;
    vif.PWDATA  <= '0;
    vif.PSTRB   <= '0;
    vif.PPROT   <= '0;
  endtask

  // Assert reset for 'cycles' clocks (also used by the reset test)
  task apply_reset(int unsigned cycles = 5);
    vif.PRESETn <= 1'b0;
    repeat (cycles) @(posedge vif.PCLK);
    vif.PRESETn <= 1'b1;
    @(posedge vif.PCLK);
  endtask

  task reset();
    bus_idle();
    apply_reset(5);
    $display("[DRV] %0t : reset done", $time);
  endtask

  task run();
    apb_transaction tr;
    forever begin
      gen2drv.get(tr);
      busy = 1;
      drive(tr);
      num_driven++;
      busy = 0;
    end
  endtask

  task drive(apb_transaction tr);
    // Idle cycles between transfers (0 = back-to-back)
    if (tr.idle_cycles > 0) begin
      vif.PSEL    <= 1'b0;
      vif.PENABLE <= 1'b0;
      repeat (tr.idle_cycles) @(posedge vif.PCLK);
    end

    // SETUP phase
    vif.PSEL    <= 1'b1;
    vif.PENABLE <= 1'b0;
    vif.PWRITE  <= tr.op;
    vif.PADDR   <= tr.addr;
    vif.PWDATA  <= (tr.op == APB_WRITE) ? tr.wdata : $urandom;  // junk on reads
    vif.PSTRB   <= tr.strb;
    vif.PPROT   <= tr.prot;
    @(posedge vif.PCLK);

    // ACCESS phase: hold everything stable until PREADY
    vif.PENABLE <= 1'b1;
    @(posedge vif.PCLK);
    while (vif.PREADY !== 1'b1) @(posedge vif.PCLK);

    // Transfer complete. Return to IDLE; if the next transfer is
    // back-to-back its SETUP assignments override these in the same step.
    vif.PSEL    <= 1'b0;
    vif.PENABLE <= 1'b0;
  endtask

endclass
