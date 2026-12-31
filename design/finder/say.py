import json,sys,re,collections
S=sys.argv[1]; src=open(S+'/ke.py').read().split("K=[r for r")[0]; exec(src)
C=lambda s:re.sub('[^a-z0-9]','',s.lower())
sold={l.split('\t')[0] for l in open(sys.argv[3])}; soldc={C(x) for x in sold}
cnt=collections.defaultdict(collections.Counter)
def one(r,shops):
    t=tr(r); n=r.get('parts') or 0
    L=[(('g',f),d) for f,d,raw in r.get('google',[])]
    if shops: L+=[(('k',f),d*.9) for f,d in r.get('known',[]) if C(f) in soldc]
    if not L: return 'nothing',False
    L.sort(key=lambda x:x[1]); (w,name),d=L[0]; fam=lambda x:C(x[1])[:6]
    nxt=[x[1] for x in L if fam(x[0])!=fam(L[0][0])]; lead=(nxt[0] if nxt else 9)-d
    say='similar'
    if n>=3:
        if d<(.6 if w=='g' else .5): say='same'
        elif d<(1.2 if w=='g' else .9): say='near'
    if say=='similar' and w=='g' and n>=5 and d<5 and lead>.25*d+.15: say='near'
    ok=t==(w,name) or (t[0]=='k' and w=='g' and C(t[1]).startswith(C(name)))
    return say,ok
for shops in (0,1):
    for kind in 'gk':
        c=collections.Counter(); R=[r for r in rows if tr(r) and tr(r)[0]==kind]
        for r in R: c[one(r,shops)]+=1
        print('shops' if shops else 'google only',{'g':'google pictures','k':'others'}[kind],len(R),{k:round(100*v/len(R),1) for k,v in sorted(c.items())})
G=[r for r in rows if tr(r) and tr(r)[0]=='g']; v=[]
for r in G: r2=dict(r); r2['known']=[]; v.append(rank(r2,0,1,tr(r)))
print('google alone first',round(100*sum(x<1 for x in v)/len(v),1),'five',round(100*sum(x<5 for x in v)/len(v),1))
