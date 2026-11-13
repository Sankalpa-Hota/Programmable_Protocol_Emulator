//      // verilator_coverage annotation
        // Bin counter used instead of covergroups: Verilator parses covergroups but does not count their bins.
        // Each bin is a name; sample(name) increments it. The report lists the percentage and every bin never hit.
        class pemu_coverage;
          string name;
          int    hits[string];
          string order[$];
        
 000003   function new(string name);
 000003     this.name = name;
          endfunction
        
 000024   function void add_bin(string b);
~000024     if (!hits.exists(b)) begin
 000024       hits[b] = 0;
 000024       order.push_back(b);
            end
          endfunction
        
 029456   function void sample(string b);
~029456     if (hits.exists(b)) hits[b]++;
          endfunction
        
 000003   function real percent();
 000003     int n = 0;
~000024     foreach (order[i]) if (hits[order[i]] > 0) n++;
 000003     return order.size() == 0 ? 0.0 : 100.0 * n / order.size();
          endfunction
        
 000003   function string report();
 000003     string s = "";
 000024     foreach (order[i]) s = {s, $sformatf("\n    %-28s %0d", order[i], hits[order[i]])};
 000003     return s;
          endfunction
        endclass
        
