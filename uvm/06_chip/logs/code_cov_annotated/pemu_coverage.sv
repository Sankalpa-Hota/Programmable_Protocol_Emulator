//      // verilator_coverage annotation
        // Bin counter used instead of covergroups: Verilator parses covergroups but does not count their bins.
        // Each bin is a name; sample(name) increments it. The report lists the percentage and every bin never hit.
        class pemu_coverage;
          string name;
          int    hits[string];
          string order[$];
        
 000027   function new(string name);
 000027     this.name = name;
          endfunction
        
 000864   function void add_bin(string b);
~000864     if (!hits.exists(b)) begin
 000864       hits[b] = 0;
 000864       order.push_back(b);
            end
          endfunction
        
 000096   function void sample(string b);
~000096     if (hits.exists(b)) hits[b]++;
          endfunction
        
 000027   function real percent();
 000027     int n = 0;
 000864     foreach (order[i]) if (hits[order[i]] > 0) n++;
 000027     return order.size() == 0 ? 0.0 : 100.0 * n / order.size();
          endfunction
        
 000027   function string report();
 000027     string s = "";
 000864     foreach (order[i]) s = {s, $sformatf("\n    %-28s %0d", order[i], hits[order[i]])};
 000027     return s;
          endfunction
        endclass
        
