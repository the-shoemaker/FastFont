"""sold.py <known.idx> <known.txt> <fonts.json of the benchmark> <google.txt> <out folder>
Packs the fonts that are only known from pictures: their names with the shop, and their letters."""
import json,sys,re,lzma,collections
idx,names,fonts,google,out=sys.argv[1:6]
one,letters=21,69; size=1470
raw=open(idx,'rb').read(); titles=open(names).read().split('\n'); about={f['title']:f for f in json.load(open(fonts))}
plain=lambda s:re.sub('[^a-z0-9]','',s.lower())
at_google={plain(l.split('\t')[0]) for l in open(google) if l.strip()}
weights=r'(extra|ultra|semi|demi|ext|ex)?[ -]?(thin|hairline|light|lt|book|regular|reg|roman|medium|med|bold|black|heavy|blk|normal)|italic|ital|oblique|\d00'
keep=[]; why=collections.Counter()
for i,t in enumerate(titles):
    e=raw[i*size:(i+1)*size]; known=sum(e[c*one+18]>0 for c in range(letters))
    family=plain(re.sub(weights,'',t,flags=re.I)); f=about[t]
    if known<14: why['too few letters']+=1; continue
    if family in at_google or plain(t) in at_google: why['at Google']+=1; continue
    shop={'Adobe Fonts':'A','Creative Fabrica':'C','DaFont':'D'}[f['source']]
    if shop=='D': shop+=re.search(r'dafont\.com/([^?]+)\.font',f['dafont_page']).group(1)
    keep.append((re.sub(r'\s+',' ',re.sub(r'(?<=[A-Za-z])-(?=[A-Z])',' ',t)).strip(),shop,e))
keep.sort(key=lambda k:k[0].lower())
open(out+'/sold.txt','w').write(''.join(f'{n}\t{s}\n' for n,s,e in keep))
data=b''.join(e for n,s,e in keep)
open(out+'/sold.letters.xz','wb').write(lzma.compress(data,check=lzma.CHECK_CRC32,preset=9|lzma.PRESET_EXTREME))
print(len(keep),dict(why),collections.Counter(s[0] for n,s,e in keep),len(open(out+'/sold.letters.xz','rb').read()))
