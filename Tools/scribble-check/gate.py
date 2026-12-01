import json, math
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
    if big<8: return ('tiny',)
    step=max(1,diag/80); R=resample(P,step)
    L=sum(math.hypot(R[k][0]-R[k-1][0],R[k][1]-R[k-1][1]) for k in range(1,len(R)))
    m=len(R); mx=sum(p[0] for p in R)/m; my=sum(p[1] for p in R)/m
    sxx=sum((p[0]-mx)**2 for p in R); syy=sum((p[1]-my)**2 for p in R); sxy=sum((p[0]-mx)*(p[1]-my) for p in R)
    th=0.5*math.atan2(2*sxy,sxx-syy)
    r1=reversals(R,math.cos(th),math.sin(th)); r2=reversals(R,-math.sin(th),math.cos(th))
    return dict(L_big=round(L/big,2), r_main=r1, r_cross=r2, wd=round(wd), ht=round(ht), ok=(L>1.4*big and max(r1,r2)>=3))

def segd2(px,py,ax,ay,bx,by):
    vx,vy=bx-ax,by-ay; L=max(vx*vx+vy*vy,1e-9); t=max(0,min(1,((px-ax)*vx+(py-ay)*vy)/L))
    dx=ax+vx*t-px; dy=ay+vy*t-py; return dx*dx+dy*dy
def near_poly(Q,x,y,r):
    r2=r*r
    return any(segd2(x,y,*Q[i],*Q[i+1])<r2 for i in range(len(Q)-1))
def hull(pts):
    p=sorted(set(pts))
    if len(p)<3: return p
    cr=lambda o,a,b:(a[0]-o[0])*(b[1]-o[1])-(a[1]-o[1])*(b[0]-o[0])
    lo=[];hi=[]
    for q in p:
        while len(lo)>=2 and cr(lo[-2],lo[-1],q)<=0: lo.pop()
        lo.append(q)
    for q in reversed(p):
        while len(hi)>=2 and cr(hi[-2],hi[-1],q)<=0: hi.pop()
        hi.append(q)
    return lo[:-1]+hi[:-1]
def inside_h(H,x,y,pad):
    c=False; j=len(H)-1
    for i in range(len(H)):
        xi,yi=H[i]; xj,yj=H[j]
        if (yi>y)!=(yj>y) and x<(xj-xi)*(y-yi)/((yj-yi) or 1e-9)+xi: c=not c
        j=i
    if c: return True
    return any(segd2(x,y,*H[i],*H[(i+1)%len(H)])<pad*pad for i in range(len(H)))

def segx(p1,p2,p3,p4):
    d=(p2[0]-p1[0])*(p4[1]-p3[1])-(p2[1]-p1[1])*(p4[0]-p3[0])
    if abs(d)<1e-12: return False
    t=((p3[0]-p1[0])*(p4[1]-p3[1])-(p3[1]-p1[1])*(p4[0]-p3[0]))/d
    u=((p3[0]-p1[0])*(p2[1]-p1[1])-(p3[1]-p1[1])*(p2[0]-p1[0]))/d
    return 0<=t<=1 and 0<=u<=1
def crossings(S, ink):
    S2=S[::2]; n=0
    for Q in ink:
        if len(Q)<2: continue
        qb=box(Q)
        for i in range(len(S2)-1):
            a,b=S2[i],S2[i+1]
            if max(a[0],b[0])<qb[0] or min(a[0],b[0])>qb[2] or max(a[1],b[1])<qb[1] or min(a[1],b[1])>qb[3]: continue
            for j in range(len(Q)-1):
                if segx(a,b,Q[j],Q[j+1]): n+=1
    return n
def cut(S, ink, w=2.2):
    H=hull(S); a,b,c,d=box(S); remove=set(); partial=set()
    for k,Q in enumerate(ink):
        qb=box(Q)
        if qb[2]<a-4 or qb[0]>c+4 or qb[3]<b-4 or qb[1]>d+4: continue
        inB=0; touched=False
        for (x,y) in Q:
            if inside_h(H,x,y,4):
                inB+=1
                if not touched and near_poly(S,x,y,8): touched=True
        if inB==0: continue
        f=inB/len(Q)
        if f>=0.6 or (touched and f>=0.3): remove.add(k)
        elif touched: remove.add(k); partial.add(k)
    return remove, partial
def cover(S, under):
    pts=S[::2]
    return sum(1 for (x,y) in pts if any((len(Q)>1 and near_poly(Q,x,y,10)) or (len(Q)==1 and math.hypot(Q[0][0]-x,Q[0][1]-y)<10) for Q in under))/len(pts)
def would_erase(S, ink, verbose=False):
    a=analyze(S)
    if not (isinstance(a,dict) and a['ok']): return None
    rem,part=cut(S,ink)
    if not rem: return None
    under=[ink[k] for k in rem]
    cov=cover(S,under); cr=crossings(S,under)
    if not (cov>=0.2 or cr>=3 or (cr>=2 and cov>=0.1)): return None
    cutOK = cov>=0.3 or cr>=4
    gone=[k for k in rem if cutOK or k not in part]
    if not gone: return None
    return dict(a=a,cov=round(cov,2),cr=cr,removed=len(gone))
