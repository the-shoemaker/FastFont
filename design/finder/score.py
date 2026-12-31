import json,sys,collections
S=sys.argv[1]
rows=[json.loads(l) for l in open(S+'/test_dump.jsonl')]; lab={}
for l in open(S+'/bench/labels.jsonl'):
    r=json.loads(l); lab[r['id']]=r
g=[r for r in rows if r.get('truth')]
def place(r):
    t=[d for f,d in r['top'] if f==r['truth']]
    return 999 if not t else sum(1 for f,d in r['top'] if f!=r['truth'] and d<t[0]-0.05)
c=collections.defaultdict(lambda:[0,0])
for r in g:
    k=lab[r['id']]['source']; c[k][0]+=1; c[k][1]+=place(r)>0
print(dict(c))
for r in g:
    if place(r)>0: print(r['id'],lab[r['id']]['source'],'|',r['title'],'|',lab[r['id']]['url'],'|',r['truth'])
G=[r for r in g if lab[r['id']]['source']=='Google Fonts']
def strict(r):
    t=[d for f,d in r['top'] if f==r['truth']]
    return 999 if not t else sum(1 for f,d in r['top'] if f!=r['truth'] and d<=t[0])
print(len(G),[round(100*sum(strict(r)<k for r in G)/len(G),1) for k in (1,5,20)],[round(100*sum(place(r)<k for r in G)/len(G),1) for k in (1,5,20)])
