# Faithful Python port of Geo.isScribble + EditorController.scribbleErase (Swift, build 238).
import math
def clamp(v,a,b): return max(a,min(b,v))
def box(P):
    xs=[p[0] for p in P]; ys=[p[1] for p in P]; return [min(xs),min(ys),max(xs),max(ys)]
W=2.2
def bb(S): b=box(S); h=W/2; return [b[0]-h,b[1]-h,b[2]+h,b[3]+h]
def resample(P,step):
    out=[P[0]]
    for i in range(1,len(P)):
        x0,y0=P[i-1]; x1,y1=P[i]; n=max(1,math.ceil(math.hypot(x1-x0,y1-y0)/step))
        for j in range(1,n+1): t=j/n; out.append((x0+(x1-x0)*t,y0+(y1-y0)*t))
    return out
def segx(a,b,c,d):
    ax,ay=a;bx,by=b;cx,cy=c;dx,dy=d
    den=(bx-ax)*(dy-cy)-(by-ay)*(dx-cx)
    if abs(den)<1e-12: return False
    t=((cx-ax)*(dy-cy)-(cy-ay)*(dx-cx))/den; u=((cx-ax)*(by-ay)-(cy-ay)*(bx-ax))/den
    return 0<=t<=1 and 0<=u<=1
def reversals(R,ux,uy,big,minspan=0.15,frac=0.35):
    pr=[x*ux+y*uy for x,y in R]; span=max(pr)-min(pr)
    if span<minspan*big: return 0
    h=span*frac; d=0; ext=pr[0]; cnt=0
    for v in pr[1:]:
        if d==0:
            if abs(v-ext)>h: d=1 if v>ext else -1; ext=v
            elif abs(v-pr[0])>abs(ext-pr[0]): ext=v
            continue
        if (v-ext)*d>0: ext=v
        elif abs(v-ext)>h: cnt+=1; d=-d; ext=v
    return cnt
def axis(R):
    m=len(R); mx=sum(p[0] for p in R)/m; my=sum(p[1] for p in R)/m
    sxx=sum((p[0]-mx)**2 for p in R); syy=sum((p[1]-my)**2 for p in R); sxy=sum((p[0]-mx)*(p[1]-my) for p in R)
    return 0.5*math.atan2(2*sxy,sxx-syy)
def selfcross(R):
    m=len(R); sc=0; i=0
    while i+2<m:
        a=R[i]; b=R[min(i+2,m-1)]; j=i+4
        while j+2<m:
            if segx(a,b,R[j],R[min(j+2,m-1)]): sc+=1
            j+=2
        i+=2
    return sc
def isScribble_old(P):
    if len(P)<8: return False
    b=box(P); wd=b[2]-b[0]; ht=b[3]-b[1]; big=max(wd,ht); diag=math.hypot(wd,ht)
    if big<12: return False
    R=resample(P,max(0.5,diag/80)); m=len(R)
    if m<8: return False
    L=sum(math.hypot(R[k][0]-R[k-1][0],R[k][1]-R[k-1][1]) for k in range(1,m))
    if L<=1.4*big: return False
    th=axis(R)
    rv=max(reversals(R,math.cos(th),math.sin(th),big),reversals(R,-math.sin(th),math.cos(th),big))
    if not (rv>=3 or (rv>=2 and L>4*big)): return False
    if rv<=4 and selfcross(R)>=1.2*max(rv,1): return False
    return True
def scale(P): b=box(P); return max(1,min(b[2]-b[0],b[3]-b[1]))
def hull(pts):
    p=sorted(set(pts))
    if len(p)<=2: return p
    def cr(o,a,b): return (a[0]-o[0])*(b[1]-o[1])-(a[1]-o[1])*(b[0]-o[0])
    lo=[];hi=[]
    for q in p:
        while len(lo)>=2 and cr(lo[-2],lo[-1],q)<=0: lo.pop()
        lo.append(q)
    for q in reversed(p):
        while len(hi)>=2 and cr(hi[-2],hi[-1],q)<=0: hi.pop()
        hi.append(q)
    return lo[:-1]+hi[:-1]
def hits(S,x,y,r):
    b=bb(S)
    if x<b[0]-r or x>b[2]+r or y<b[1]-r or y>b[3]+r: return False
    r2=r*r
    if len(S)==1: return (S[0][0]-x)**2+(S[0][1]-y)**2<r2
    for i in range(len(S)-1):
        ax,ay=S[i]; dx=S[i+1][0]-ax; dy=S[i+1][1]-ay; L=dx*dx+dy*dy
        t=clamp(((x-ax)*dx+(y-ay)*dy)/L,0,1) if L>0 else 0
        if (ax+t*dx-x)**2+(ay+t*dy-y)**2<r2: return True
    return False
def coverage(P,under):
    if not under: return 0
    rad=min(10,0.3*scale(P)); on=0
    for x,y in P:
        if any(hits(S,x,y,rad+W/2) for S in under): on+=1
    return on/len(P)
def crossings(P,under):
    n=len(P); cnt=0
    for S in under:
        q=bb(S); m=len(S)
        if m<2: continue
        i=0
        while i+2<n:
            a=P[i]; b=P[min(i+2,n-1)]; i+=2
            if max(a[0],b[0])<q[0] or min(a[0],b[0])>q[2] or max(a[1],b[1])<q[1] or min(a[1],b[1])>q[3]: continue
            for j in range(m-1):
                if segx(a,b,S[j],S[j+1]): cnt+=1
    return cnt
def cut(strokes_idx, ink, P):
    """returns (remove set, partial-cut set) like Geo.scribbleCut (add -> ids that get trimmed)"""
    if len(P)<3: return set(),set()
    H=hull(P)
    if len(H)<3: return set(),set()
    sb=box(P); sz=scale(P); pad=min(4,0.08*sz); touch=min(8,0.25*sz)
    def inside(x,y):
        c=False; j=len(H)-1
        for i in range(len(H)):
            xi,yi=H[i]; xj,yj=H[j]
            if (yi>y)!=(yj>y) and x<(xj-xi)*(y-yi)/((yj-yi) or 1e-9)+xi: c=not c
            j=i
        if c: return True
        for i in range(len(H)):
            a=H[i]; b=H[(i+1)%len(H)]; vx=b[0]-a[0]; vy=b[1]-a[1]; L=max(vx*vx+vy*vy,1e-9)
            t=clamp(((x-a[0])*vx+(y-a[1])*vy)/L,0,1)
            if math.hypot(a[0]+vx*t-x,a[1]+vy*t-y)<pad: return True
        return False
    def near(px,py,r2):
        for j in range(len(P)-1):
            ax,ay=P[j]; vx=P[j+1][0]-ax; vy=P[j+1][1]-ay; L=max(vx*vx+vy*vy,1e-9); t=clamp(((px-ax)*vx+(py-ay)*vy)/L,0,1)
            if (ax+vx*t-px)**2+(ay+vy*t-py)**2<r2: return True
        return False
    remove=set(); add=set()
    for k in strokes_idx:
        Q=ink[k]; b=bb(Q)
        if b[2]<sb[0]-pad or b[0]>sb[2]+pad or b[3]<sb[1]-pad or b[1]>sb[3]+pad: continue
        touched=False; inB=0; m=0; rr=touch+W/2; r2=rr*rr
        def visit(x,y):
            nonlocal m,inB,touched
            m+=1
            if inside(x,y):
                inB+=1
                if not touched and near(x,y,r2): touched=True
        for j in range(len(Q)):
            visit(*Q[j])
            if j+1<len(Q):
                dx=Q[j+1][0]-Q[j][0]; dy=Q[j+1][1]-Q[j][1]; d=math.hypot(dx,dy)
                if d>4:
                    kk=min(40,int(d/3)); K=max(kk,2)
                    for t in range(1,K): f=t/K; visit(Q[j][0]+dx*f,Q[j][1]+dy*f)
        if m==0 or inB==0: continue
        f=inB/m
        if f>=0.6 or (touched and f>=0.45): remove.add(k); continue
        span=max(b[2]-b[0],b[3]-b[1])
        if touched and span<3.5*max(sz,max(sb[2]-sb[0],sb[3]-sb[1])): remove.add(k); continue
        if touched: remove.add(k); add.add(k)
    return remove,add
def erase_old(P, ink, pool=None):
    """EditorController.scribbleErase: True when it would erase. ink = strokes already on the page."""
    idx=list(range(len(ink))) if pool is None else pool
    rem,add=cut(idx,ink,P)
    if not rem: return False
    under=[ink[k] for k in rem]
    cov=coverage(P,under); cr=crossings(P,under)
    if not (cov>=0.25 or cr>=3 or (cr>=2 and cov>=0.125)): return False
    whole=[k for k in rem if k not in add and _whole(ink[k],P)]
    if whole:
        hs=sorted(bb(ink[k])[3]-bb(ink[k])[1] for k in whole); b=box(P)
        if max(b[2]-b[0],b[3]-b[1])<1.5*hs[len(hs)//2]: return False
    partial={k for k in rem if k in add} if add else set()
    partial={k for k in rem if not _whole(ink[k],P)} if add else set()
    cutOK=cov>=0.25 or cr>=3
    removed=[k for k in rem if cutOK or k not in partial]
    return bool(cutOK or len(rem)>len(partial))
def _whole(S,P):
    r,a=cut([0],[S],P); return 0 in r and 0 not in a

# ---------------- candidate new rules ----------------
def turns(R, big, ang=120):
    """sharp direction reversals along the path (each zigzag leg end is one), window ~10% of the stroke's size"""
    m=len(R)
    if m<5: return 0
    # cumulative length
    cl=[0.0]
    for k in range(1,m): cl.append(cl[-1]+math.hypot(R[k][0]-R[k-1][0],R[k][1]-R[k-1][1]))
    win=max(1.5,0.1*big); cosT=math.cos(math.radians(ang)); cnt=0; last=-1e9; a=0; b=0
    for k in range(m):
        while a<k and cl[k]-cl[a]>win: a+=1
        while b<m-1 and cl[b]-cl[k]<win: b+=1
        if a==k or b==k: continue
        ux=R[k][0]-R[a][0]; uy=R[k][1]-R[a][1]; vx=R[b][0]-R[k][0]; vy=R[b][1]-R[k][1]
        lu=math.hypot(ux,uy); lv=math.hypot(vx,vy)
        if lu<0.5*win or lv<0.5*win: continue
        if (ux*vx+uy*vy)/(lu*lv)<cosT and cl[k]-last>1.5*win: cnt+=1; last=cl[k]
    return cnt
def shape_feats(P):
    b=box(P); wd=b[2]-b[0]; ht=b[3]-b[1]; big=max(wd,ht); diag=math.hypot(wd,ht)
    R=resample(P,max(0.5,diag/80)); m=len(R)
    L=sum(math.hypot(R[k][0]-R[k-1][0],R[k][1]-R[k-1][1]) for k in range(1,m))
    th=axis(R)
    rv=max(reversals(R,math.cos(th),math.sin(th),big),reversals(R,-math.sin(th),math.cos(th),big))
    tn=turns(R,big)
    return dict(big=big,L=L,rv=rv,tn=tn,R=R,m=m)
def isScribble_new(P, prm):
    if len(P)<8: return False
    b=box(P); big=max(b[2]-b[0],b[3]-b[1])
    if big<prm['floor']: return False
    F=shape_feats(P)
    if F['m']<8 or F['L']<=1.4*big: return False
    rv=max(F['rv'], F['tn'] if prm['useturns'] else 0)
    if not (rv>=3 or (rv>=2 and F['L']>4*big)): return False
    if rv<=prm['loopyMax'] and selfcross(F['R'])>=1.2*max(rv,1): return False
    return True
def erase_new(P, ink, pool, prm):
    rem,add=cut(pool,ink,P)
    if not rem: return False
    under=[ink[k] for k in rem]
    cov=coverage(P,under); cr=crossings(P,under)
    if not (cov>=0.25 or cr>=3 or (cr>=2 and cov>=0.125)): return False
    whole=[k for k in rem if _whole(ink[k],P)]
    if whole:
        hs=sorted(bb(ink[k])[3]-bb(ink[k])[1] for k in whole); b=box(P); hm=hs[len(hs)//2]
        F=shape_feats(P); legs=max(F['rv'],F['tn'])
        need=prm['rel'] if legs<=prm['relLegs'] else prm['rel2']
        if max(b[2]-b[0],b[3]-b[1])<need*hm: return False
    partial={k for k in rem if not _whole(ink[k],P)} if add else set()
    cutOK=cov>=0.25 or cr>=3
    return bool(cutOK or len(rem)>len(partial))

def kind_new(P, prm):
    """None (not a scratch-out), 'strong', or 'loopy' (few legs that cross themselves: only on clear overlap)"""
    if len(P)<8: return None
    b=box(P); big=max(b[2]-b[0],b[3]-b[1])
    if big<prm['floor']: return None
    F=shape_feats(P)
    if F['m']<8 or F['L']<=1.4*big: return None
    rv=F['rv']
    if not (rv>=3 or (rv>=2 and F['L']>4*big)): return None
    if rv<=4 and selfcross(F['R'])>=1.2*max(rv,1): return 'loopy'
    return 'strong'
def erase_v2(P, ink, pool, prm, kind):
    rem,add=cut(pool,ink,P)
    if not rem: return False
    under=[ink[k] for k in rem]
    cov=coverage(P,under); cr=crossings(P,under)
    if prm.get('retrace') and is_retrace(P,under): return False
    if kind=='loopy':
        if not (cr>=prm['lcr'] and cov>=prm['lcov']): return False
    elif prm.get('fewcr') and shape_feats(P)['rv']<=4 and not (cr>=prm['fewcr'] or (cr>=prm['fewcr']-1 and cov>=0.5)): return False
    elif not (cov>=0.25 or cr>=3 or (cr>=2 and cov>=0.125)): return False
    whole=[k for k in rem if _whole(ink[k],P)]
    if prm.get('sure') and cov>=prm['sure'] and cr>=prm['surecr'] and crossings_steep(P,under)>=prm['surecr']: return True
    if prm.get('cutonly') and not whole:
        F=shape_feats(P)
        if F['rv']<=4 and selfcross(F['R'])<prm['cutonly']: return False
    if whole:
        hs=sorted(bb(ink[k])[3]-bb(ink[k])[1] for k in whole); b=box(P); hm=hs[len(hs)//2]
        F=shape_feats(P); legs=F['rv']
        need=prm['rel'] if legs<=prm['relLegs'] else prm['rel2']
        if max(b[2]-b[0],b[3]-b[1])<need*hm: return False
    partial={k for k in rem if not _whole(ink[k],P)} if add else set()
    cutOK=cov>=0.25 or cr>=3
    return bool(cutOK or len(rem)>len(partial))
def crossings_steep(P,under,minang=30):
    n=len(P); cnt=0; s=math.sin(math.radians(minang))
    for S in under:
        q=bb(S); m=len(S)
        if m<2: continue
        i=0
        while i+2<n:
            a=P[i]; b=P[min(i+2,n-1)]; i+=2
            if max(a[0],b[0])<q[0] or min(a[0],b[0])>q[2] or max(a[1],b[1])<q[1] or min(a[1],b[1])>q[3]: continue
            ux=b[0]-a[0]; uy=b[1]-a[1]; lu=math.hypot(ux,uy)
            if lu<1e-9: continue
            for j in range(m-1):
                if segx(a,b,S[j],S[j+1]):
                    vx=S[j+1][0]-S[j][0]; vy=S[j+1][1]-S[j][1]; lv=math.hypot(vx,vy)
                    if lv>1e-9 and abs(ux*vy-uy*vx)/(lu*lv)>=s: cnt+=1
    return cnt
def plen(S): return sum(math.hypot(S[k][0]-S[k-1][0],S[k][1]-S[k-1][1]) for k in range(1,len(S)))
def is_retrace(P,under):
    """going over a stroke again (to darken it): one stroke underneath, about as long, that the new line follows all along"""
    if len(under)!=1: return False
    U=under[0]; lp=plen(P); lu=plen(U)
    if lu<0.6*lp: return False
    rad=max(2.5,0.12*scale(P))
    near=sum(1 for x,y in U if hits(P,x,y,rad))/max(1,len(U))
    return near>=0.8
