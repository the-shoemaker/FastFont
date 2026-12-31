import sys,re
def rd(f):
    d={};k={}
    for l in open(f):
        if '\t' not in l or l[0]=='#': continue
        r,rest=l.rstrip('\n').split('\t',1); key=rest.split('” h')[0]
        k[key]=k.get(key,0)+1; d[key+'#%d'%k[key]]=(r,rest)
    return d
a,b=rd(sys.argv[1]),rd(sys.argv[2]); same=[x for x in a if x in b]
R=lambda v:999 if v=='-' else int(v)
for n,d in(('a',a),('b',b)): v=[R(d[x][0]) for x in same]; print(n,len(v),'first',sum(x<=1 for x in v),'five',sum(x<=5 for x in v),'twelve',sum(x<=12 for x in v))
for x in same:
    if a[x][0]!=b[x][0]: print(a[x][0],'->',b[x][0],x, '|', b[x][1].split('|',1)[1][:330])
