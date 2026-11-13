//      // verilator_coverage annotation
        // Bin counter used instead of covergroups: Verilator parses covergroups but does not count their bins.
        // Each bin is a name; sample(name) increments it. The report lists the percentage and every bin never hit.
        class pemu_coverage;
          string name;
          int    hits[string];
          string order[$];
        
 000020   function new(string name);
 000020     this.name = name;
          endfunction
        
 001020   function void add_bin(string b);
~001020     if (!hits.exists(b)) begin
 001020       hits[b] = 0;
 001020       order.push_back(b);
            end
          endfunction
        
 000054   function void sample(string b);
~000054     if (hits.exists(b)) hits[b]++;
          endfunction
        
 000020   function real percent();
 000020     int n = 0;
 001020     foreach (order[i]) if (hits[order[i]] > 0) n++;
 000020     return order.size() == 0 ? 0.0 : 100.0 * n / order.size();
          endfunction
        
 000020   function string report();
 000020     string s = "";
 001020     foreach (order[i]) s = {s, $sformatf("\n    %-28s %0d", order[i], hits[order[i]])};
 000020     return s;
          endfunction
        endclass
        
