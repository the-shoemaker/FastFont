import json,zipfile,os,subprocess,sys
B=sys.argv[1]; L={}
for l in open(B+'/labels.jsonl'):
    r=json.loads(l)
    L[r['id']]=r
q=set(int(x) for x in open(B+'/quick1200.txt'))
want={i for i,r in L.items() if i not in q and r['source']!='Google Fonts'}
print(len(want),flush=True)
for n in range(1,16):
    z=f'{B}/zip/{n:02d}.zip'
    if os.path.exists(z+'.done'): continue
    subprocess.run(['curl','-sL','--retry','5','-C','-','-o',z,f'https://github.com/whatfontis/WhatFontIs-Bench/releases/download/v2.0/WhatFontIs-Bench_v2.0_images_part{n:02d}.zip'],check=True)
    k=0
    with zipfile.ZipFile(z) as a:
        for m in a.infolist():
            b=os.path.basename(m.filename)
            if b.endswith('.jpg') and b[:-4].isdigit() and int(b[:-4]) in want and m.file_size<20_000_000:
                open(f'{B}/img2/{b}','wb').write(a.read(m)); k+=1
    os.remove(z); open(z+'.done','w').close(); print(n,k,flush=True)
print('done')
