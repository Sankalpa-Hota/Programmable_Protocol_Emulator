//      // verilator_coverage annotation
        // Bin counter used instead of covergroups: Verilator parses covergroups but does not count their bins.
        // Each bin is a name; sample(name) increments it. The report lists the percentage and every bin never hit.
        class pemu_coverage;
          string name;
          int    hits[string];
          string order[$];
        
 000006   function new(string name);
 000006     this.name = name;
          endfunction
        
 000102   function void add_bin(string b);
~000102     if (!hits.exists(b)) begin
 000102       hits[b] = 0;
 000102       order.push_back(b);
            end
          endfunction
        
 020072   function void sample(string b);
~020072     if (hits.exists(b)) hits[b]++;
          endfunction
        
 000006   function real percent();
 000006     int n = 0;
 000102     foreach (order[i]) if (hits[order[i]] > 0) n++;
 000006     return order.size() == 0 ? 0.0 : 100.0 * n / order.size();
          endfunction
        
 000006   function string report();
 000006     string s = "";
 000102     foreach (order[i]) s = {s, $sformatf("\n    %-28s %0d", order[i], hits[order[i]])};
 000006     return s;
          endfunction
        endclass
        
