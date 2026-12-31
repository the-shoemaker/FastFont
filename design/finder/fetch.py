import json,urllib.request,struct,zlib,os,random,sys
from concurrent.futures import ThreadPoolExecutor
L=[json.loads(l) for l in open('labels.jsonl')]; by={x['id']:x for x in L}
q=[int(x) for x in open('quick1200.txt')]; qs=set(q)
random.seed(7)
test=[i for i in q]                                   # whole quick set
g=[x['id'] for x in L if x['source']=='Google Fonts' and x['id'] not in qs]; random.shuffle(g)
seen={};tune=[]
for i in g:
    f=by[i]['family']
    if seen.get(f,0)<1: seen[f]=1; tune.append(i)
tune=tune[:450]
json.dump({'test':test,'tune':tune},open('split.json','w')); want=set(test+tune)
print(len(test),sum(by[i]['source']=='Google Fonts' for i in test),len(tune))
def rng(u,a,b):
    for t in range(4):
        try:
            r=urllib.request.Request(u,headers={'Range':f'bytes={a}-{b}','User-Agent':'curl/8'}); return urllib.request.urlopen(r,timeout=60).read()
        except Exception as e: err=e
    raise err
def part(n):
    u=f'https://github.com/whatfontis/WhatFontIs-Bench/releases/download/v2.0/WhatFontIs-Bench_v2.0_images_part{n:02d}.zip'
    r=urllib.request.urlopen(urllib.request.Request(u,method='HEAD',headers={'User-Agent':'curl/8'})); size=int(r.headers['Content-Length']); real=r.url
    t=rng(real,size-70000,size-1); e=t.rfind(b'PK\5\6'); cs,co=struct.unpack('<II',t[e+12:e+20]); cd=rng(real,co,co+cs-1); p=0; todo=[]
    while cd[p:p+4]==b'PK\1\2':
        m,=struct.unpack('<H',cd[p+10:p+12]); c,uz,nl,xl,cl=struct.unpack('<IIHHH',cd[p+20:p+34]); off,=struct.unpack('<I',cd[p+42:p+46]); name=cd[p+46:p+46+nl].decode(); p+=46+nl+xl+cl
        b=os.path.basename(name)
        if b.endswith('.jpg') and b[:-4].isdigit() and int(b[:-4]) in want and not os.path.exists('img/'+b): todo.append((b,m,c,off))
    def one(x):
        b,m,c,off=x; d=rng(real,off,off+30+400+c); nl,xl=struct.unpack('<HH',d[26:30]); z=d[30+nl+xl:30+nl+xl+c]
        open('img/'+b,'wb').write(zlib.decompress(z,-15) if m==8 else z)
    with ThreadPoolExecutor(6) as ex: list(ex.map(one,todo))
    return n,len(todo)
with ThreadPoolExecutor(4) as ex:
    for r in ex.map(part,range(1,16)): print(r,flush=True)
