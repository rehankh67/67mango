exec(open('gate.py').read())
import statistics
H0=[[tuple(p) for p in s] for s in json.load(open('handwriting.json'))]
SC0=[[tuple(p) for p in s] for ss in json.load(open('strokes.json')) for s in ss]
def sc(S,k): return [(x*k,y*k) for x,y in S]
src=open('sim.py').read(); exec(src[src.index("def words_under"):src.index("def erase")])

def isScrib(P, floor):
    if len(P)<8: return False
    a,b,c,d=box(P); wd=c-a; ht=d-b; big=max(wd,ht); diag=math.hypot(wd,ht)
    if big<floor: return False
    step=max(0.5,diag/80); R=resample(P,step); m=len(R)
    L=sum(math.hypot(R[k][0]-R[k-1][0],R[k][1]-R[k-1][1]) for k in range(1,m))
    if L<=1.4*big: return False
    mx=sum(p[0] for p in R)/m; my=sum(p[1] for p in R)/m
    sxx=sum((p[0]-mx)**2 for p in R); syy=sum((p[1]-my)**2 for p in R); sxy=sum((p[0]-mx)*(p[1]-my) for p in R)
    th=0.5*math.atan2(2*sxy,sxx-syy)
    def rev(ux,uy):
        pr=[x*ux+y*uy for x,y in R]; span=max(pr)-min(pr)
        if span<0.15*big: return 0
        h=span*0.35; dd=0; ext=pr[0]; cnt=0
        for v in pr[1:]:
            if dd==0:
                if abs(v-ext)>h: dd=1 if v>ext else -1; ext=v
                elif abs(v-pr[0])>abs(ext-pr[0]): ext=v
                continue
            if (v-ext)*dd>0: ext=v
            elif abs(v-ext)>h: cnt+=1; dd=-dd; ext=v
        return cnt
    rv=max(rev(math.cos(th),math.sin(th)),rev(-math.sin(th),math.cos(th)))
    if not (rv>=3 or (rv>=2 and L>4*big)): return False
    if rv<=4:
        R2=R[::2]; scn=0
        for i in range(len(R2)-1):
            for j in range(i+2,len(R2)-1):
                if segx(R2[i],R2[i+1],R2[j],R2[j+1]): scn+=1
        if scn>=1.2*max(rv,1): return False   # loopy: cursive writing, not a scratch-out
    return True

def gate(S, ink, P):
    a,b,c,d=box(S); wd=c-a; ht=d-b; s=min(wd,ht); big=max(wd,ht)
    pad=min(4,P['padk']*s); tr=min(8,P['trk']*s); cr_r=min(10,P['covk']*s)
    Hh=hull(S); remove=[]; partial=[]
    for k,Q in enumerate(ink):
        if len(Q)<2: continue
        qb=box(Q)
        if qb[2]<a-pad or qb[0]>c+pad or qb[3]<b-pad or qb[1]>d+pad: continue
        inB=0; touched=False
        for (x,y) in Q:
            if inside_h(Hh,x,y,pad):
                inB+=1
                if not touched and near_poly(S,x,y,tr): touched=True
        if inB==0: continue
        f=inB/len(Q)
        if f>=P['fwhole'] or (touched and f>=P['ftouch']): remove.append(k)
        elif touched: partial.append(k)
    if not remove and not partial: return False
    under=[ink[k] for k in remove+partial]
    # relative size: bigger than the letters it erases
    if remove and P['rel']>0:
        hs=sorted(box(ink[k])[3]-box(ink[k])[1] for k in remove); hm=hs[len(hs)//2]
        if big < P['rel']*hm: return False
    pts=S[::2]
    cov=sum(1 for (x,y) in pts if any(near_poly(Q,x,y,cr_r) for Q in under))/len(pts)
    cr=crossings(S,under)
    ok = cov>=P['cov'] or cr>=P['cr'] or (cr>=P['cr']-1 and cov>=P['cov']/2)
    if not ok: return False
    cutOK = cov>=0.3 or cr>=4
    return bool(remove) or cutOK

def evaluate(P, floor, verbose=False):
    fp={}; tp={}
    for k in (0.5,1,2):
        H=[sc(s,k) for s in H0]; n=0; bad=[]
        for i,s in enumerate(H):
            if not isScrib(s, floor*1): continue
            ink=H[:i]+H[i+1:]   # everything else on the page, before AND after (writing next to / over letters)
            if gate(s,ink,P): n+=1; bad.append(i)
        fp[k]=(n,bad[:12])
        S=[sc(s,k) for s in SC0]; m=0; tot=0
        for s in S:
            if not isScrib(s, floor): continue
            tot+=1
            if gate(s, words_under(s) if k==1 else [sc(q,1) for q in words_under(s)], P): m+=1
        tp[k]=(m,tot)
    return fp,tp
P=dict(padk=0.08,trk=0.25,covk=0.3,fwhole=0.6,ftouch=0.45,rel=1.5,cov=0.25,cr=3)   # what the app uses
fp,tp=evaluate(P,12)
print('handwriting that would erase something (scale 0.5x/1x/2x):', fp)
print('scribbles over a word that erase it (scale 0.5x/1x/2x):', tp)
