//      // verilator_coverage annotation
        // Bin counter used instead of covergroups: Verilator parses covergroups but does not count their bins.
        // Each bin is a name; sample(name) increments it. The report lists the percentage and every bin never hit.
        class pemu_coverage;
          string name;
          int    hits[string];
          string order[$];
        
 000036   function new(string name);
 000036     this.name = name;
          endfunction
        
 003204   function void add_bin(string b);
~003204     if (!hits.exists(b)) begin
 003204       hits[b] = 0;
 003204       order.push_back(b);
            end
          endfunction
        
 000100   function void sample(string b);
~000100     if (hits.exists(b)) hits[b]++;
          endfunction
        
 000036   function real percent();
 000036     int n = 0;
 003204     foreach (order[i]) if (hits[order[i]] > 0) n++;
 000036     return order.size() == 0 ? 0.0 : 100.0 * n / order.size();
          endfunction
        
 000036   function string report();
 000036     string s = "";
 003204     foreach (order[i]) s = {s, $sformatf("\n    %-28s %0d", order[i], hits[order[i]])};
 000036     return s;
          endfunction
        endclass
        
