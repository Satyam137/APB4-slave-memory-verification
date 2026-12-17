//==============================================================================
// File        : apb_env.sv
// Description : Builds and connects generator, driver, monitor, scoreboard.
//==============================================================================
class apb_env;

  apb_generator  gen;
  apb_driver     drv;
  apb_monitor    mon;
  apb_scoreboard sb;

  mailbox #(apb_transaction) gen2drv;
  mailbox #(apb_transaction) mon2sb;

  virtual apb_if vif;

  function new(virtual apb_if vif);
    this.vif = vif;
    gen2drv  = new();
    mon2sb   = new();
    gen      = new(gen2drv);
    drv      = new(vif, gen2drv);
    mon      = new(vif, mon2sb);
    sb       = new(mon2sb);
  endfunction

  // Start the always-running components
  task start();
    fork
      drv.run();
      mon.run();
      sb.run();
    join_none
  endtask

  // Wait until everything the generator produced has been driven and checked
  task wait_for_end(int unsigned timeout_cycles = 200000);
    fork
      begin
        wait (drv.num_driven == gen.num_sent);
        repeat (5) @(posedge vif.PCLK);
        wait (mon2sb.num() == 0);
      end
      begin
        wait (mon.hang_detected);
        apb_report::error("ENV", "Slave hang detected - stopping test");
        repeat (2) @(posedge vif.PCLK);   // let the SVA checks report too
      end
      begin
        repeat (timeout_cycles) @(posedge vif.PCLK);
        apb_report::error("ENV", "Test timeout");
      end
    join_any
    disable fork;
  endtask

  function void report();
    sb.report();
    // Every driven transfer must be seen by the monitor (or dropped in reset)
    if (!mon.hang_detected &&
        drv.num_driven != mon.num_observed + mon.num_dropped_in_reset)
      apb_report::error("ENV", $sformatf("Driven %0d transfers but monitor saw %0d (+%0d in reset)",
                        drv.num_driven, mon.num_observed, mon.num_dropped_in_reset));
  endfunction

endclass
