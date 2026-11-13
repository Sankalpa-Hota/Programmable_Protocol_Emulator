module tb_top;
  `include "pemu_py.svh"
  initial begin
    int r;
    string w;
    r = py_exec("from pemu.asm import assemble\nfrom pemu.iss import Engine, Config\np = assemble('set pins, 1\\nset pins, 0\\n')\n");
    w = py_eval_str("' '.join('%04x' % x for x in p.words)");
    $display("assembled: %s", w);
    r = py_exec("c = Config(set_base=2, set_count=1)\nm = [0]*64\nm[:len(p.words)] = p.words\nc.wrap_bot, c.wrap_top = 0, 1\ne = Engine(c, m)\ne.restart(0)\nfor _ in range(5): e.clock(enable=1)\n");
    $display("model pins_out after 5 clocks: %0h", py_eval_int("e.pins_out"));
    $finish;
  end
endmodule
