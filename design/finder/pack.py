import sys,os,json,lzma,glob
S,out=sys.argv[1],sys.argv[2]
slugs=json.load(open(S+'/slugs.json'))
files=sorted(f for f in os.listdir(S+'/gf') if f.endswith('.ttf'))
idx=open(S+'/all.model.idx','rb').read()
assert len(idx)==len(files)*1470,(len(idx),len(files))
rows=[]
for f in files:
    slug,style=f[:-4].rsplit('-',1)
    fam=slugs[slug] if slug in slugs else None
    assert fam,(slug,)
    rows.append((fam if isinstance(fam,str) else fam['family'])+'\t'+style)
open(out+'/google.txt','w').write('\n'.join(rows)+'\n')
c=lzma.compress(idx,format=lzma.FORMAT_XZ,check=lzma.CHECK_CRC32,preset=6)
open(out+'/google.letters.xz','wb').write(c)
print(len(files),len(c),rows[:3],rows[-1])
