import json, math
def box(P): xs=[p[0] for p in P]; ys=[p[1] for p in P]; return min(xs),min(ys),max(xs),max(ys)
def resample(P, step):
    out=[P[0]]
    for i in range(1,len(P)):
        x0,y0=P[i-1]; x1,y1=P[i]; n=max(1,math.ceil(math.hypot(x1-x0,y1-y0)/step))
        for j in range(1,n+1): t=j/n; out.append((x0+(x1-x0)*t,y0+(y1-y0)*t))
    return out
def reversals(R, ux, uy, frac=0.35):
    pr=[x*ux+y*uy for x,y in R]; span=max(pr)-min(pr)
    if span<6: return 0
    h=span*frac; d=0; ext=pr[0]; cnt=0
    for v in pr[1:]:
        if d==0:
            if abs(v-ext)>h: d=1 if v>ext else -1; ext=v
            elif abs(v-pr[0])>abs(ext-pr[0]): ext=v
            continue
        if (v-ext)*d>0: ext=v
        elif abs(v-ext)>h: cnt+=1; d=-d; ext=v
    return cnt
def analyze(P):
    if len(P)<8: return ('short',)
    a,b,c,d=box(P); wd=c-a; ht=d-b; big=max(wd,ht); diag=math.hypot(wd,ht)
    if big<32: return ('tiny',)
    step=max(1,diag/80); R=resample(P,step)
    L=sum(math.hypot(R[k][0]-R[k-1][0],R[k][1]-R[k-1][1]) for k in range(1,len(R)))
    m=len(R); mx=sum(p[0] for p in R)/m; my=sum(p[1] for p in R)/m
    sxx=sum((p[0]-mx)**2 for p in R); syy=sum((p[1]-my)**2 for p in R); sxy=sum((p[0]-mx)*(p[1]-my) for p in R)
    th=0.5*math.atan2(2*sxy,sxx-syy)
    r1=reversals(R,math.cos(th),math.sin(th)); r2=reversals(R,-math.sin(th),math.cos(th))
    rv=max(r1,r2)
    return dict(L_big=round(L/big,2), r_main=r1, r_cross=r2, wd=round(wd), ht=round(ht), ok=(L>1.4*big and (rv>=3 or (rv>=2 and L>4*big))))
pages=json.load(open("strokes.json"))
fails=[]
for pi,ss in enumerate(pages):
    for si,s in enumerate(ss):
        a=analyze(s)
        if not (isinstance(a,dict) and a['ok']): fails.append((pi,si,a))
print(len(fails),'fail of',sum(map(len,pages)))
for f in fails: print(f)

# ---------- old (build 60-62) turn-based test, for comparison
def old_turns(P):
    if len(P)<8: return False
    a,b,c,d=box(P); wd=c-a; ht=d-b; big=max(wd,ht); diag=math.hypot(wd,ht)
    if big<8: return False
    step=max(1,diag/80); R=resample(P,step); m=len(R)
    L=sum(math.hypot(R[k][0]-R[k-1][0],R[k][1]-R[k-1][1]) for k in range(1,m))
    if L<=1.8*big: return False
    win=max(2,int(max(3,min(wd,ht,40)*0.25)/step)); turns=0; k=win; last=-1000
    while k+win<m:
        ax=R[k][0]-R[k-win][0]; ay=R[k][1]-R[k-win][1]; bx=R[k+win][0]-R[k][0]; by=R[k+win][1]-R[k][1]
        la=math.hypot(ax,ay); lb=math.hypot(bx,by)
        if la>1e-6 and lb>1e-6 and (ax*bx+ay*by)/(la*lb)<-0.35 and k-last>win: turns+=1; last=k
        k+=1
    return turns>=3
print('old turn-based passes:', sum(old_turns(s) for ss in pages for s in ss), 'of', sum(map(len,pages)))
