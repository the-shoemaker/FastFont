import sys; sys.argv=[sys.argv[0]]+sys.argv[1:]
src=open(sys.argv[1]+'/rank.py').read().split("if __name__")[0].replace("for r in rows: n=len(r.get('parts',[])); r['x']=X[k:k+n].astype(np.float32)/255; k+=n",'''
for r in rows:
    r['w']=[]
    for w in r.get('ways',[]): n=len(w); r['w'].append({'parts':w,'x':X[k:k+n].astype(np.float32)/255}); k+=n
''')
exec(src)
HOM=dict(zip("АВЕКМНОРСТХУІаеорсухіİıМΑΒΕΖΗΙΚΜΝΟΡΤΥΧ","ABEKMHOPCTXYIaeopcyxiIiMABEZHIKMNOPTYX"))
ALT={}
for g in ["cC","oO0","sS","vV","wW","xX","zZ","uU","kK","pP","Il1i!","jJ","yY","5S","8B","mM","tT","fF"]:
    for a in g: ALT.setdefault(a,set()).update(g)
def score2(r,cap,wa,wm,pen,mode):
    D=[];n=0;M=[];I=[]
    for p,x in zip(r['parts'],r['x']):
        t=''.join(HOM.get(c,c) for c in p['t'])
        if len(t)!=1: continue
        best=None
        opts=[t]+(sorted(ALT.get(t,set())-{t}) if pen<1 else [])
        for k,c in enumerate(opts):
            if c not in P: continue
            g,m=col(c); d=((g-x)**2).mean(1); a=np.log(p['b'][2]/p['b'][3])-np.log(np.maximum(m[:,2],1e-3)/np.maximum(m[:,3],1e-3))
            s=d+wa*a**2+(pen if k else 0); s[m[:,2]<=0]=9; s=np.minimum(s,cap)
            if best is None: best=s;bm=m.copy()
            else:
                w=s<best; best=np.where(w,s,best); bm[w]=m[w]
        if best is None: continue
        D.append(best); M.append(bm); I.append((-(p['b'][1]+p['b'][3]),p['b'][3],p['b'][0]+p['b'][2]/2))
    if not D: return None
    D=np.stack(D,1); tot=D.mean(1)
    if len(D[0])>1 and wm>0:
        M2=np.stack([np.stack([m[:,1],m[:,1]+m[:,3]],1) for m in M],1).reshape(F,-1); I2=np.array([[b,b+h] for b,h,_ in I]).reshape(-1); XX=np.repeat([x for _,_,x in I],2); Q=np.stack([np.ones(len(XX)),XX-XX.mean()],1) if len(I)>2 else np.ones((len(XX),1)); Q,_=np.linalg.qr(Q); MQ=M2-(M2@Q)@Q.T; ic=I2-Q@(Q.T@I2); mc=MQ; sc=(mc*ic).sum(1)/np.maximum((mc**2).sum(1),1e-9); e=((ic-sc[:,None]*mc)/np.median([h for _,h,_ in I]))**2
        tot=tot+wm*np.minimum(e,0.02).mean(1)
    return tot
def many(fn,r):
    # each way of reading: the one whose best font fits best
    best=None
    for w in r['w']:
        s=fn(w)
        if s is not None and (best is None or s.min()<best.min()): best=s
    return best
def run(fn,rows,verbose=False):
    t=[0,0,0];n=0;bad=[]
    for r in rows:
        f=truth(r)
        if not f: continue
        n+=1; s=many(fn,r)
        if s is None: bad.append((r['text'],r.get('read'),r['title'],'-')); continue
        b=ranks(s); rk=int((b<=b[famid[f[0]]]).sum())-1; t[0]+=rk==0;t[1]+=rk<5;t[2]+=rk<20
        if rk: bad.append((r['text'],r.get('read'),r['title'],rk,[k for k in famid if b[famid[k]]==b.min()][:1]))
    return n,[round(x/n,3) for x in t],bad
if __name__=='__main__':
    for a in [(.12,.6,0,2),(.12,.6,2,2),(.06,.6,2,2),(.2,.6,2,2),(.12,.3,2,2),(.12,.6,1,.01),(.12,.6,2,.01),(.12,.6,2,.03)]:
        n,t,bad=run(lambda r:score2(r,*a,0),rows); print(a,n,t,flush=True)
