//==============================================================================
// File        : apb_tests.sv
// Description : Test library. apb_base_test holds the common flow and
//               reusable stimulus routines; each derived test overrides
//               stimulus() to choose what to run.
//
//   Test name      Class               What it does
//   -------------  ------------------  -----------------------------------------
//   random         apb_random_test     constrained-random mix of all traffic
//   directed       apb_directed_test   reset values, unique pattern write/read,
//                                      address-map boundaries
//   strobe         apb_strobe_test     all 16 PSTRB combinations, read back
//   error          apb_error_test      error injection via derived transactions
//   b2b            apb_b2b_test        back-to-back transfers, no idle cycles
//   reset          apb_reset_test      reset asserted in the middle of traffic
//   full           apb_full_test       everything above in one run (coverage)
//==============================================================================
class apb_base_test;

  apb_env env;
  string  name = "base";

  function new(virtual apb_if vif);
    env = new(vif);
  endfunction

  // Overridden by each test
  virtual task stimulus();
  endtask

  task run();
    apb_report::info("TEST", {"Starting test: ", name});
    env.start();
    env.drv.reset();
    stimulus();
    env.wait_for_end();
    env.report();
    final_status();
  endtask

  function void final_status();
    if (env.sb.num_checked == 0)
      apb_report::error("TEST", "No transfers were checked");
    $display("==============================================================");
    if (apb_report::errors == 0)
      $display(" TEST PASSED : %s  (%0d transfers checked)", name, env.sb.num_checked);
    else
      $display(" TEST FAILED : %s  (%0d errors)", name, apb_report::errors);
    $display("==============================================================");
  endfunction

  //----------------------------------------------------------------------------
  // Reusable stimulus routines
  //----------------------------------------------------------------------------
  // Read every word of the mapped space (privileged, so no access error)
  task read_all();
    for (int a = 0; a < 'hC0; a += 4)
      env.gen.read(a, 3'b001);
  endtask

  task do_random(int unsigned n);
    apb_transaction bp = new();
    env.gen.run_random(bp, n);
  endtask

  task do_directed();
    // 1. Reset values of the whole map
    read_all();
    // 2. Unique pattern in every writable word, then read everything back
    for (int a = 0; a < 'h80; a += 4)
      env.gen.write(a, {8'hA5, 8'(a), ~8'(a), 8'h5A});
    read_all();
    // 3. Address-map boundaries (first/last word of each region + beyond)
    foreach (boundary_addrs[i]) begin
      env.gen.write(boundary_addrs[i], 32'h1234_5678 + i);
      env.gen.read (boundary_addrs[i]);
    end
  endtask

  bit [31:0] boundary_addrs[] = '{32'h00, 32'h5C, 32'h60, 32'h7C, 32'h80, 32'hBC,
                                  32'hC0, 32'hC4, 32'hFC, 32'h100, 32'hFFFF_FFFC};

  task do_strobe();
    bit [31:0] addrs[] = '{32'h10, 32'h64};
    foreach (addrs[i]) begin
      for (int s = 0; s < 16; s++) begin
        env.gen.write(addrs[i], 32'h0000_0000, 4'hF);          // clear
        env.gen.write(addrs[i], 32'hA1B2_C3D4, 4'(s));          // partial write
        env.gen.read (addrs[i]);                                // check lanes
      end
    end
  endtask

  task do_errors(int unsigned n_each);
    apb_misaligned_txn mis   = new();
    apb_unmapped_txn   unmap = new();
    apb_ro_write_txn   rowr  = new();
    apb_unpriv_txn     unpr  = new();
    // Known data first so corruption by an errored write would be visible
    for (int a = 0; a < 'h80; a += 4) env.gen.write(a, 32'hFACE_0000 | a);
    // Base-class handle + derived object = polymorphic error injection
    env.gen.run_random(mis,   n_each);
    env.gen.run_random(unmap, n_each);
    env.gen.run_random(rowr,  n_each);
    env.gen.run_random(unpr,  n_each);
    // Memory must be unchanged after all the rejected accesses
    read_all();
  endtask

  task do_b2b(int unsigned n);
    apb_b2b_txn bp = new();
    env.gen.run_random(bp, n);
    // write->read pairs to the same address with zero idle cycles
    for (int a = 0; a < 'h40; a += 4) begin
      env.gen.write(a, $urandom, 4'hF, 3'b001, 0);
      env.gen.read (a, 3'b001, 0);
    end
  endtask

  task do_reset_in_traffic(int unsigned n);
    int unsigned target = env.gen.num_sent + n/2;
    do_random(n);
    // Assert reset while traffic is running
    wait (env.drv.num_driven >= target);
    apb_report::info("TEST", "Asserting reset during traffic");
    env.drv.apply_reset(3);
    // After reset: memory must be back to reset values
    wait (env.drv.num_driven == env.gen.num_sent);
    read_all();
  endtask

endclass

//==============================================================================
class apb_random_test extends apb_base_test;
  function new(virtual apb_if vif); super.new(vif); name = "random"; endfunction
  virtual task stimulus(); do_random(2000); endtask
endclass

class apb_directed_test extends apb_base_test;
  function new(virtual apb_if vif); super.new(vif); name = "directed"; endfunction
  virtual task stimulus(); do_directed(); endtask
endclass

class apb_strobe_test extends apb_base_test;
  function new(virtual apb_if vif); super.new(vif); name = "strobe"; endfunction
  virtual task stimulus(); do_strobe(); endtask
endclass

class apb_error_test extends apb_base_test;
  function new(virtual apb_if vif); super.new(vif); name = "error"; endfunction
  virtual task stimulus(); do_errors(100); endtask
endclass

class apb_b2b_test extends apb_base_test;
  function new(virtual apb_if vif); super.new(vif); name = "b2b"; endfunction
  virtual task stimulus(); do_b2b(500); endtask
endclass

class apb_reset_test extends apb_base_test;
  function new(virtual apb_if vif); super.new(vif); name = "reset"; endfunction
  virtual task stimulus(); do_reset_in_traffic(400); endtask
endclass

class apb_full_test extends apb_base_test;
  function new(virtual apb_if vif); super.new(vif); name = "full"; endfunction
  virtual task stimulus();
    do_directed();
    do_strobe();
    do_errors(50);
    do_b2b(300);
    do_random(1500);
  endtask
endclass
