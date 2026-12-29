"""Wire resistance and capacitance per um of each routing layer, fitted to a routed chip.

The flow estimates wires from the technology LEF before routing. The LEF has no coupling to neighbouring
wires, so its capacitance is about half of what extraction finds after routing. This script adds up the
length of every net per layer (DEF), takes the extracted capacitance and resistance of the net (SPEF) and
solves a least-squares fit. The result goes into LAYERS_RC in src/config.json (pF/um and kohm/um).

usage: python3 scripts/fit_wire_rc.py <routed .def> <extracted .spef>
"""
import re,sys
def solve(A,b):
    n=len(b);M=[r[:]+[v] for r,v in zip(A,b)]
    for i in range(n):
        p=max(range(i,n),key=lambda k:abs(M[k][i]));M[i],M[p]=M[p],M[i]
        for k in range(n):
            if k!=i:
                f=M[k][i]/M[i][i]
                M[k]=[x-f*y for x,y in zip(M[k],M[i])]
    return [M[i][n]/M[i][i] for i in range(n)]
def fit(X,y):
    n=len(X[0]);A=[[0]*n for _ in range(n)];b=[0]*n
    for r,v in zip(X,y):
        for i in range(n):
            b[i]+=r[i]*v
            for j in range(n):A[i][j]+=r[i]*r[j]
    return solve(A,b)
L={}; on=False;name=None
F=("Metal1","Metal2","Metal3","Metal4","v1","v2","v3")
for l in open(sys.argv[1]):
    if l.startswith("NETS"):on=True;continue
    if l.startswith("END NETS"):break
    if not on:continue
    m=re.match(r"\s+- (\S+) ",l)
    if m:name=m.group(1).replace("\\","");L[name]=dict.fromkeys(F,0.0)
    m=re.search(r"(?:ROUTED|NEW) (Metal\d) (?:TAPER )?\( (\S+) (\S+)(?: \d+)? \)(?: \( (\S+) (\S+)(?: \d+)? \))?(.*)",l)
    if m:
        lay,x,y,x2,y2,rest=m.groups()
        if x2:
            dx=0 if x2=="*" else abs(int(x2)-int(x)); dy=0 if y2=="*" else abs(int(y2)-int(y)); L[name][lay]+=(dx+dy)/1000
        v=re.search(r"Via(\d)",l)
        if v:L[name]["v"+v.group(1)]+=1
idx={};C={};Rr={};sec=None;cur=None
for l in open(sys.argv[2]):
    if l.startswith("*NAME_MAP"):sec="m";continue
    if l.startswith("*PORTS"):sec=None
    if sec=="m" and l.startswith("*"):
        a=l.split();idx[a[0]]=a[1].replace("\\","");continue
    if l.startswith("*D_NET"):
        a=l.split();cur=idx[a[1]];C[cur]=float(a[2]);Rr[cur]=0;sec=None
    elif l.startswith("*RES"):sec="r"
    elif l.startswith("*END"):sec=None
    elif sec=="r":Rr[cur]+=float(l.split()[3])
print(len(L),len(C),"matched",len(set(L)&set(C)))
tot={k:sum(v[k] for v in L.values()) for k in F};print(tot)
N=[n for n in L if n in C and sum(L[n][k] for k in F[:4])>20]
c=fit([[L[n][k] for k in F[1:4]]+[1.0] for n in N],[C[n] for n in N]);print("cap pF/um M2 M3 M4, const",c)
r=fit([[L[n][k] for k in F[1:4]]+[L[n]["v1"]+L[n]["v2"]+L[n]["v3"]] for n in N],[Rr[n] for n in N]);print("res ohm/um M2 M3 M4, per via",r)
lef={"Metal2":.2*1.81e-5+2*4.47e-5,"Metal3":.2*1.2e-5+2*4.48e-5,"Metal4":.2*8.94e-6+2*4.5e-5};print("lef",lef)
print("total C real %.1f pF, by LEF %.1f pF"%(sum(C[n] for n in N),sum(L[n][k]*lef[k] for n in N for k in lef)))
m=sum(C[n] for n in N)/len(N);p=lambda n:sum(a*b for a,b in zip(c,[L[n][k] for k in F[1:4]]+[1]))
print("R2 cap",1-sum((C[n]-p(n))**2 for n in N)/sum((C[n]-m)**2 for n in N))
