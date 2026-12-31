import json,sys,re
S=sys.argv[1]; rows=[json.loads(l) for l in open(sys.argv[2])]
C=lambda s:re.sub('[^a-z0-9]','',s.lower())
g=json.load(open(S+'/slugs.json')); fams=sorted({v for v in g.values()},key=lambda x:-len(C(x))); 
def tr(r):
    if r['source']!='Google Fonts': return ('k',r['title'])
    t=C(r['title'])
    for f in fams:
        if t.startswith(C(f)): return ('g',f)
def rank(r,off,scale,truth):
    allv=[(('g',f),d) for f,d,raw in r.get('google',[])]+[(('k',f),d*scale+off) for f,d in r.get('known',[])]
    t=[d for f,d in allv if f==truth or (truth[0]=='k' and f[0]=='g' and C(truth[1]).startswith(C(f[1])))]
    if not t: return 999
    return sum(1 for f,d in allv if d<min(t)-1e-9)
K=[r for r in rows if r['source']!='Google Fonts']; G=[r for r in rows if r['source']=='Google Fonts' and tr(r)]
print(len(K),len(G))
for off in (0,.1,.2,.3):
  for sc in (1,.9):
    a=[rank(r,off,sc,tr(r)) for r in K]; b=[rank(r,off,sc,tr(r)) for r in G]; P=lambda v,n:round(100*sum(x<n for x in v)/len(v),1)
    print(off,sc,'known',P(a,1),P(a,5),P(a,20),'google',P(b,1),P(b,5),'all',P(a+b,1),P(a+b,5))
def d0(r): return [d for f,d in r.get('known',[]) if f==r['title']]
v=sorted(d0(r)[0] for r in K if d0(r)); print('right distance',[round(v[int(len(v)*q)],2) for q in (.1,.25,.5,.75,.9)])
w=sorted(r['known'][0][1] for r in G if r.get('known')); print('best known for google pictures',[round(w[int(len(w)*q)],2) for q in (.02,.05,.1,.25,.5)])
for t in (.3,.4,.5,.6,.8,1,1.2): print(t,'right',round(100*sum(1 for r in K if r.get('known') and r['known'][0][0]==r['title'] and r['known'][0][1]<t)/len(K),1),'wrong',round(100*sum(1 for r in K if r.get('known') and r['known'][0][0]!=r['title'] and r['known'][0][1]<t)/len(K),1),'google called known',round(100*sum(x<t for x in w)/len(G),1))
