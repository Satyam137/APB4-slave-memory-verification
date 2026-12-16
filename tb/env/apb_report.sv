//==============================================================================
// File        : apb_report.sv
// Description : Central error counter / message helper for all TB classes.
//==============================================================================
class apb_report;

  static int unsigned errors;
  static int unsigned max_print = 25;   // avoid flooding the log

  static function void error(string id, string msg);
    errors++;
    if (errors <= max_print)
      $display("ERROR   [%s] %0t : %s", id, $time, msg);
    else if (errors == max_print + 1)
      $display("ERROR   [REPORT] further error messages suppressed");
  endfunction

  static function void info(string id, string msg);
    $display("INFO    [%s] %0t : %s", id, $time, msg);
  endfunction

endclass
