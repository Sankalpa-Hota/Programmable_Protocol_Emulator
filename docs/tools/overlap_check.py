import pymupdf,sys,glob
def spans(p):
    out=[]
    for b in p.get_text("dict")["blocks"]:
        for l in b.get("lines",[]):
            for s in l["spans"]:
                if s["text"].strip(): out.append((pymupdf.Rect(s["bbox"]),s["text"]))
    return out
tot=0
for f in sys.argv[1:]:
    d=pymupdf.open(f)
    for i,p in enumerate(d):
        S=spans(p)
        for a in range(len(S)):
            for b in range(a+1,len(S)):
                r=S[a][0]&S[b][0]
                if r.is_valid and not r.is_empty and r.width>1.5 and r.height>2.5:
                    tot+=1;print(f.split('/')[-1],"p",i+1,repr(S[a][1][:30]),"|",repr(S[b][1][:30]))
print("overlaps",tot)
