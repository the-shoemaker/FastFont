import numpy as np,json,re,sys
S=sys.argv[1]; which=sys.argv[2]
CH="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789&!?@#$%€"; P={c:i for i,c in enumerate(CH)}
names=open(S+'/gfidx.names').read().split('\n'); F=len(names); slug=json.load(open(S+'/slugs.json')); fam=[slug.get(n.rsplit('-',1)[0],'?') for n in names]
sh=np.memmap(S+'/gfidx.shapes',dtype=np.uint8,mode='r',shape=(F,len(CH),576)); met=np.fromfile(S+'/gfidx.met',dtype=np.float32).reshape(F,len(CH),4)
famid={f:i for i,f in enumerate(sorted(set(fam)))}; fid=np.array([famid[f] for f in fam])
rows=[json.loads(l) for l in open(f'{S}/{which}.jsonl')]; X=np.fromfile(f'{S}/{which}.shapes',dtype=np.uint8).reshape(-1,576); k=0
for r in rows: n=len(r.get('parts',[])); r['x']=X[k:k+n].astype(np.float32)/255; k+=n
cache={}
def col(c):
    if c not in cache: cache[c]=(sh[:,P[c]].astype(np.float32)/255, met[:,P[c]])
    return cache[c]
def canon(f): return re.sub(r'[^a-z0-9]','',f.lower())
CF=sorted(((canon(g),g) for g in famid),key=lambda x:-len(x[0]))
def truth(r):
    t=canon(r['title'])
    for c,g in CF:
        if c and t.startswith(c): return [g]
    return []
def score(r,wa=0.6,wm=1.0):
    tot=np.zeros(F);n=0; fb=[];ib=[]
    for p,x in zip(r['parts'],r['x']):
        c=p['t']
        if len(c)!=1 or c not in P: continue
        g,m=col(c); ok=m[:,2]>0
        d=((g-x)**2).mean(1); a=np.log(p['b'][2]/p['b'][3])-np.log(np.maximum(m[:,2],1e-3)/np.maximum(m[:,3],1e-3))
        s=d+wa*np.minimum(a**2,0.5); s[~ok]=0.6; tot+=s; n+=1
        fb.append(m); ib.append((-(p['b'][1]+p['b'][3]),p['b'][3]))   # bottom (up), height
    if n==0: return None
    tot/=n
    if n>1 and wm>0:
        # one size and one baseline for all letters
        M=np.stack([np.stack([m[:,1],m[:,1]+m[:,3]],1) for m in fb],1).reshape(F,-1); I=np.array([[b,b+h] for b,h in ib]).reshape(-1)
        mc=M-M.mean(1,keepdims=True); ic=I-I.mean(); s=(mc*ic).sum(1)/np.maximum((mc**2).sum(1),1e-9); res=((ic-s[:,None]*mc)**2).mean(1)/ (np.abs(I).max()*0+np.median([h for _,h in ib])**2)
        tot+=wm*np.minimum(res,0.3)
    return tot
def ranks(s):
    b=np.full(len(famid),9.); np.minimum.at(b,fid,s); return b
if __name__=='__main__':
    for wa,wm in [(0.6,0),(0.6,2),(0.3,4),(1.2,4),(0.6,8)]:
        t1=t5=t20=n=miss=0; bad=[]
        for r in rows:
            f=truth(r)
            if not f: miss+=1; continue
            n+=1
            s=score(r,wa,wm) if 'parts' in r else None
            if s is None: bad.append((r['text'],r['family'],'-')); continue
            b=ranks(s); rk=(b<b[famid[f[0]]]).sum(); t1+=rk==0; t5+=rk<5; t20+=rk<20
            if rk>0: bad.append((r['text'],r.get('read'),r['family'],int(rk)))
        print(wa,wm,'n',n,'miss',miss,'top1 %.3f top5 %.3f top20 %.3f'%(t1/n,t5/n,t20/n))
    for b in bad[:70]: print(b)
