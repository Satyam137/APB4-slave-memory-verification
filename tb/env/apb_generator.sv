//==============================================================================
// File        : apb_generator.sv
// Description : Creates stimulus and sends deep copies to the driver.
//   * run_random() : randomizes a "blueprint" object N times. Assigning a
//                    derived class to the blueprint changes the stimulus
//                    (polymorphism) without touching the generator.
//   * write()/read(): helper tasks for directed tests.
//==============================================================================
class apb_generator;

  mailbox #(apb_transaction) gen2drv;
  int unsigned               num_sent;

  function new(mailbox #(apb_transaction) gen2drv);
    this.gen2drv = gen2drv;
  endfunction

  // Constrained-random stimulus from a blueprint object
  task run_random(apb_transaction blueprint, int unsigned count);
    repeat (count) begin
      if (!blueprint.randomize())
        $fatal(1, "[GEN] Randomization failed");
      send(blueprint.copy());
    end
  endtask

  // Directed write
  task write(bit [31:0] addr, bit [31:0] data,
             bit [3:0] strb = 4'hF, bit [2:0] prot = 3'b001, int unsigned idle = 0);
    apb_transaction t = new();
    t.op = APB_WRITE; t.addr = addr; t.wdata = data;
    t.strb = strb;    t.prot = prot; t.idle_cycles = idle;
    send(t);
  endtask

  // Directed read
  task read(bit [31:0] addr, bit [2:0] prot = 3'b001, int unsigned idle = 0);
    apb_transaction t = new();
    t.op = APB_READ; t.addr = addr; t.wdata = '0;
    t.strb = 4'h0;   t.prot = prot; t.idle_cycles = idle;
    send(t);
  endtask

  task send(apb_transaction t);
    gen2drv.put(t);
    num_sent++;
  endtask

endclass
