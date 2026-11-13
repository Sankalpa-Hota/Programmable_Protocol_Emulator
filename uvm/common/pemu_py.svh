// SystemVerilog side of the DPI-C Python bridge (pemu_py_dpi.cc).
import "DPI-C" function int    py_exec(input string code);
import "DPI-C" function longint py_eval_int(input string expr);
import "DPI-C" function string py_eval_str(input string expr);
