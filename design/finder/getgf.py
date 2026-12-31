import json,re,os,urllib.request,urllib.parse,hashlib,time
from concurrent.futures import ThreadPoolExecutor
t=open('gf.json').read(); D=json.loads(t[t.index('{'):])['familyMetadataList']
CH="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789&!?@#$%€"
def get(u):
    for k in range(5):
        try: return urllib.request.urlopen(urllib.request.Request(u,headers={'User-Agent':'FontManager/1.0'}),timeout=40).read()
        except urllib.error.HTTPError as e:
            if e.code==400: return None
            time.sleep(1+k*2)
        except Exception: time.sleep(1+k*2)
    return None
def one(f):
    n=f['family']; st=sorted(f['fonts']); it=any(s.endswith('i') for s in st); slug=re.sub('[^A-Za-z0-9]+','_',n)
    miss=[s for s in st if not os.path.exists(f'gf/{slug}-{s}.ttf')]
    if not miss: return 0
    if it: ax=':ital,wght@'+';'.join(sorted(f"{int(s.endswith('i'))},{s.rstrip('i')}" for s in st))
    else: ax=':wght@'+';'.join(sorted(st,key=int))
    css=get('https://fonts.googleapis.com/css2?family='+urllib.parse.quote(n)+ax+'&text='+urllib.parse.quote(CH))
    if not css: return n
    k=0
    for b in css.decode().split('@font-face')[1:]:
        s=re.search(r'font-style:\s*(\w+)',b)[1]; w=re.search(r'font-weight:\s*(\d+)',b)[1]; u=re.search(r'url\((https:[^)]+)\)',b)[1]
        d=get(u)
        if d: open(f"gf/{slug}-{w}{'i' if s=='italic' else ''}.ttf",'wb').write(d); k+=1
    return k
bad=[]
with ThreadPoolExecutor(10) as ex:
    for i,r in enumerate(ex.map(one,D)):
        if isinstance(r,str): bad.append(r)
        if i%200==0: print(i,flush=True)
json.dump({re.sub('[^A-Za-z0-9]+','_',f['family']):f['family'] for f in D},open('slugs.json','w'))
print('bad',bad)
