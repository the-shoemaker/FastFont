# Writes the letter model: how a letter's 24 x 24 shape becomes 32 numbers in which fonts differ most and photographs least, and the way back.
import sys,struct; exec(open(sys.argv[1]+'/lda.py').read().rsplit("if __name__=='__main__':",1)[0])
K=int(sys.argv[5]) if len(sys.argv)>5 else 32
use=[r for r in rows if r['id']%2==0] if sys.argv[3]=='half' else rows
W=train(use,K,.3,.3)
def pack(M):  # rows of int8 with a scale each
    s=np.abs(M).max(1)/127; return s.astype('<f4').tobytes()+np.round(M/s[:,None]).astype(np.int8).tobytes()
out=b'FFLM1\0\0\0'+struct.pack('<iii',len(CH),K,24)
for c in CH:
    g,m=col(c); ok=m[:,2]>0; g=g[ok]; w=W[c]; w=(lambda s:np.round(w/s)*s)(np.abs(w).max(1,keepdims=True)/127)
    y=g@w.T; a,b=np.percentile(y,[.3,99.7],axis=0); mean=g.mean(0); ym=y.mean(0)
    C=(y-ym).T@(y-ym)+1e-3*len(y)*np.eye(K)/len(y); D=np.linalg.solve(C,(y-ym).T@(g-mean)).T   # 576 x K
    base=mean-D@ym; err=((y@D.T+base-g)**2).mean(); 
    if c in 'aRg&': print(c,'back again, mean square error',err)
    out+=struct.pack('<I',ord(c))+pack(w)+((a+b)/2).astype('<f4').tobytes()+((b-a)/15).astype('<f4').tobytes()+pack(D.T)+base.astype('<f4').tobytes()
open(sys.argv[4],'wb').write(out); print(len(out))
