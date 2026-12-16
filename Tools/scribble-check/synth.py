import json,glob,sys,math,random,os
sys.path.insert(0,'.'); import port as geo
random.seed(7)
def words(maxn=400):
    """word boxes from real pages: neighbouring handwriting strokes on one line"""
    W=[]
    files=sorted(glob.glob('/tmp/nb/*.json'))
    for f in files:
        pages=json.load(open(f))
        for pi,ss in enumerate(pages):
            ss=[[tuple(p) for p in s] for s in ss]
            bbs=[geo.box(s) if s else None for s in ss]
            used=set()
            for i,b in enumerate(bbs):
                if b is None or i in used: continue
                h=b[3]-b[1]; w=b[2]-b[0]
                if not (5<h<28 and w<40): continue
                grp=[i]; box=list(b)
                for j in range(i+1,min(len(ss),i+40)):
                    c=bbs[j]
                    if c is None: continue
                    ch=c[3]-c[1]
                    if ch>35 or c[2]-c[0]>60: continue
                    cy=(c[1]+c[3])/2; by=(box[1]+box[3])/2
                    if abs(cy-by)<0.6*(box[3]-box[1]+ch)/2 and c[0]<box[2]+7 and c[2]>box[0]-7:
                        grp.append(j); box=[min(box[0],c[0]),min(box[1],c[1]),max(box[2],c[2]),max(box[3],c[3])]
                if len(grp)>=2 and box[2]-box[0]>=8:
                    used.update(grp); W.append((f.split('/')[-1],pi,grp,box))
    random.shuffle(W); return W[:maxn]
def jitter(P,a=0.35): return [(x+random.gauss(0,a),y+random.gauss(0,a)) for x,y in P]
def densify(P,step=1.0):
    return geo.resample(P,step)
def gen(style,box):
    x0,y0,x1,y1=box; w=x1-x0; h=y1-y0; cx=(x0+x1)/2; cy=(y0+y1)/2
    m=lambda: random.uniform(0.9,1.3)
    if style=='vzig':   # up-down legs travelling along the word
        n=max(5,int(w/random.uniform(3,7))); amp=h*m(); P=[]
        for k in range(n+1):
            x=x0-1+(w+2)*k/n+random.gauss(0,0.6); y=cy+(amp/2 if k%2 else -amp/2)+random.gauss(0,1)
            P.append((x,y))
    elif style=='hzig': # left-right sweeps over the word, drifting down a little
        n=random.randint(4,9); P=[]
        for k in range(n+1):
            x=(x1+2 if k%2 else x0-2)+random.gauss(0,1.5); y=y0+h*0.2+h*0.6*k/n+random.gauss(0,0.8)
            P.append((x,y))
    elif style=='loops': # cursive-like coil along the word
        r=h*0.55*m(); turns=max(3,int(w/(r*1.2))); P=[]
        for t in range(turns*24+1):
            a=2*math.pi*t/24; P.append((x0+(w)*t/(turns*24)+r*0.8*math.cos(a), cy+r*math.sin(a)))
    elif style=='scrub': # tight circling on the spot
        rx=max(w,h)/2*m(); ry=h/2*m(); P=[]; k=random.randint(3,6)
        for t in range(k*24+1):
            a=2*math.pi*t/24; P.append((cx+rx*math.cos(a)+random.gauss(0,0.5),cy+ry*math.sin(a)+random.gauss(0,0.5)))
    elif style=='tightzig': # small fast zigzag, low amplitude, many legs (shallow)
        n=max(6,int(w/random.uniform(1.5,3))); amp=h*random.uniform(0.5,0.8); P=[]
        for k in range(n+1):
            P.append((x0+w*k/n,cy+(amp/2 if k%2 else -amp/2)+random.gauss(0,0.6)))
    elif style=='hatch': # diagonal back-and-forth
        n=max(5,int(w/random.uniform(3,6))); P=[]
        for k in range(n+1):
            P.append((x0+w*k/n+(h*0.4 if k%2 else -h*0.4), cy+(h*0.6 if k%2 else -h*0.6)))
    return jitter(densify(P,1.0),0.25)
REAL=[[tuple(p) for p in s] for ss in json.load(open('strokes.json')) for s in ss]
def real_on(box):
    s=random.choice(REAL); b=geo.box(s); sw=max(b[2]-b[0],1); sh=max(b[3]-b[1],1)
    x0,y0,x1,y1=box; tw=(x1-x0)*random.uniform(1.0,1.2); th=(y1-y0)*random.uniform(1.0,1.4); cx=(x0+x1)/2; cy=(y0+y1)/2
    return densify([(cx+(x-(b[0]+b[2])/2)*tw/sw, cy+(y-(b[1]+b[3])/2)*th/sh) for x,y in s],1.0)
STYLES=['vzig','hzig','loops','scrub','tightzig','hatch','real']
def evaluate(isS, erase, W, styles=STYLES, show=False):
    cache={}; res={s:[0,0,0] for s in styles}; misses=[]
    for f,pi,grp,box in W:
        if f not in cache: cache[f]=json.load(open('/tmp/nb/'+f))
        ss=[[tuple(p) for p in s] for s in cache[f][pi]]
        for st in styles:
            P=real_on(box) if st=='real' else gen(st,box)
            if len(P)<3: continue
            b=geo.box(P); pool=[k for k in range(len(ss)) if not (geo.bb(ss[k])[2]<b[0]-6 or geo.bb(ss[k])[0]>b[2]+6 or geo.bb(ss[k])[3]<b[1]-6 or geo.bb(ss[k])[1]>b[3]+6)]
            r=res[st]; r[2]+=1
            if isS(P):
                r[0]+=1
                if erase(P,ss,pool): r[1]+=1
                else: misses.append((st,'gate',f,pi,box,P))
            else: misses.append((st,'shape',f,pi,box,P))
    return res,misses
if __name__=='__main__':
    W=words(250); print('words',len(W), 'median w/h', sorted(b[2]-b[0] for *_,b in W)[len(W)//2], sorted(b[3]-b[1] for *_,b in W)[len(W)//2])
    json.dump(W,open('/tmp/pdfs/words.json','w'))
    res,miss=evaluate(geo.isScribble_old, geo.erase_old, W)
    for k,v in res.items(): print(f"{k:9s} shape-ok {v[0]}/{v[2]}  erased {v[1]}/{v[2]}")
