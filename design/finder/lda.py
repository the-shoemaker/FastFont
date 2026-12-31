import sys; exec(open(sys.argv[1]+'/rank2.py').read().split("if __name__=='__main__':")[0])
rng=np.random.default_rng(1); G=24
def warp(x,n):
    # x: N,24,24 -> jittered copies: small shifts/scales of the box, blur, gain, soft noise
    N=len(x); out=[]
    yy,xx=np.meshgrid(np.arange(G)+.5,np.arange(G)+.5,indexing='ij')
    for _ in range(n):
        a=rng.normal(0,0.022,(N,4))*G   # moves of left,right,top,bottom
        sx=(G+a[:,1]-a[:,0])/G; sy=(G+a[:,3]-a[:,2])/G
        sh_=rng.normal(0,.012,(N,1,1))
        X=a[:,0,None,None]+xx[None]*sx[:,None,None]+sh_*(yy[None]-12)-.5; Y=a[:,2,None,None]+yy[None]*sy[:,None,None]-.5
        x0=np.floor(X).astype(int);y0=np.floor(Y).astype(int);fx=X-x0;fy=Y-y0
        def at(i,j):
            v=np.zeros_like(X); ok=(i>=0)&(i<G)&(j>=0)&(j<G); n_=np.broadcast_to(np.arange(N)[:,None,None],X.shape); v[ok]=x[n_[ok],j[ok],i[ok]]; return v
        v=(at(x0,y0)*(1-fx)+at(x0+1,y0)*fx)*(1-fy)+(at(x0,y0+1)*(1-fx)+at(x0+1,y0+1)*fx)*fy
        # gain: thicker or thinner strokes
        b=(v+np.roll(v,1,1)+np.roll(v,-1,1)+np.roll(v,1,2)+np.roll(v,-1,2))/5
        g=rng.normal(0,.16,(N,1,1)); v=np.clip((v*.6+b*.4)+g*4*(b*(1-b)),0,1)
        z=rng.normal(0,.10,(N,G,G)); z=(z+np.roll(z,1,1)+np.roll(z,1,2)+np.roll(np.roll(z,1,1),1,2))/2; v=np.clip(v+z*(0.15+3*b*(1-b)),0,1)
        out.append(v)
    return np.stack(out,1)
def real_cov(rows):
    R=[]
    for r in rows:
        f=truth(r)
        if not f or not r['w']: continue
        r=r['w'][0]; s=score2(r,.12,.6,0,2,0)
        if s is None: continue
        mine=np.where(fid==famid[f[0]])[0]; j=mine[s[mine].argmin()]
        for p,x in zip(r['parts'],r['x']):
            t=p['t']
            if len(t)==1 and t in P and met[j,P[t],2]>0:
                d=x-col(t)[0][j]
                if (d**2).mean()<.06: R.append(d)
    R=np.array(R); return R.T@R/len(R),len(R)
def train(rows,k,lam,mix):
    Cr,n=real_cov(rows) if mix>0 else (0,0); W={}
    for c in CH:
        g,m=col(c); ok=np.where((m[:,2]>0))[0]
        pick=rng.choice(ok,min(700,len(ok)),replace=False); base=g[pick].reshape(-1,G,G); a=warp(base,6).reshape(len(pick),6,-1); d=(a-g[pick][:,None]).reshape(-1,576); Sw=d.T@d/len(d)
        Sw=(1-mix)*Sw+mix*Cr
        h=g[ok]-g[ok].mean(0); Sb=h.T@h/len(ok)
        Sw=Sw+lam*np.trace(Sw)/576*np.eye(576)
        L=np.linalg.cholesky(Sw); Li=np.linalg.inv(L); M=Li@Sb@Li.T; w,V=np.linalg.eigh(M); V=V[:,::-1][:,:k]; w=w[::-1][:k]
        W[c]=(V.T@Li).astype(np.float32)
    return W
def proj(W): return {c:(col(c)[0]@W[c].T) for c in CH}
def score3(r,W,E,cap,wa,wm,pen,k,sat='min'):
    D=[];M=[];I=[]
    for p,x in zip(r['parts'],r['x']):
        t=''.join(HOM.get(c,c) for c in p['t'])
        if len(t)!=1: continue
        best=None
        for q,c in enumerate([t]+(sorted(ALT.get(t,set())-{t}) if pen<99 else [])):
            if c not in P: continue
            m=met[:,P[c]]; e=E[c]-W[c]@x; d=(e**2).mean(1); a=np.log(p['b'][2]/p['b'][3])-np.log(np.maximum(m[:,2],1e-3)/np.maximum(m[:,3],1e-3))
            s=d+wa*a**2+(pen if q else 0); s[m[:,2]<=0]=1e3
            s=np.minimum(s,cap) if sat=='min' else cap*(1-np.exp(-s/cap))
            if best is None: best=s;bm=m.copy()
            else: w=s<best; best=np.where(w,s,best); bm[w]=m[w]
        if best is None: continue
        D.append(best);M.append(bm);I.append((-(p['b'][1]+p['b'][3]),p['b'][3],p['b'][0]+p['b'][2]/2))
    if not D: return None
    tot=np.stack(D,1).mean(1)
    if len(D)>1 and wm>0:
        M2=np.stack([np.stack([m[:,1],m[:,1]+m[:,3]],1) for m in M],1).reshape(F,-1); I2=np.array([[b,b+h] for b,h,_ in I]).reshape(-1); XX=np.repeat([x for _,_,x in I],2); Q=np.stack([np.ones(len(XX)),XX-XX.mean()],1) if len(I)>2 else np.ones((len(XX),1)); Q,_=np.linalg.qr(Q); MQ=M2-(M2@Q)@Q.T; ic=I2-Q@(Q.T@I2); mc=MQ; sc=(mc*ic).sum(1)/np.maximum((mc**2).sum(1),1e-9); e=((ic-sc[:,None]*mc)/np.median([h for _,h,_ in I]))**2
        tot=tot+wm*np.minimum(e,0.02).mean(1)
    return tot
if __name__=='__main__':
    import time
    half=[r for r in rows if r['id']%2==0]; other=[r for r in rows if r['id']%2]
    for (k,lam,mix) in [(48,.3,0),(48,.3,.3)]:
        W=train(half,k,lam,mix); E=proj(W)
        # typical distance of the right font
        for a in [(4,30,0,999),(8,30,0,999),(20,30,0,999),(4,30,150,999),(8,30,150,999),(8,30,600,999),(20,30,600,999),(8,30,600,1.0),(8,60,1500,1.0),(8,30,1500,.5)]:
            n,t,bad=run(lambda r:score3(r,W,E,*a,k),other); print(k,lam,mix,a,n,t,flush=True)
