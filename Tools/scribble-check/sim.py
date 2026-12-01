import json, math
exec(open('scrib.py').read().split("pages=json.load")[0])
pages=[[[tuple(p) for p in s] for s in ss] for ss in json.load(open("strokes.json"))]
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
def words_under(S):
    R=S; m=len(R); mx=sum(p[0] for p in R)/m; my=sum(p[1] for p in R)/m
    sxx=sum((p[0]-mx)**2 for p in R); syy=sum((p[1]-my)**2 for p in R); sxy=sum((p[0]-mx)*(p[1]-my) for p in R)
    th=0.5*math.atan2(2*sxy,sxx-syy); ux,uy=math.cos(th),math.sin(th); vx,vy=-uy,ux
    pu=[(p[0]-mx)*ux+(p[1]-my)*uy for p in R]; pv=[(p[0]-mx)*vx+(p[1]-my)*vy for p in R]
    span=max(pu)-min(pu); cross=max(pv)-min(pv)
    # writing is horizontal: letters go along x, height from the scribble's vertical extent
    a,b,c,d=box(S); h=max(8,min(22,(d-b)*0.45)); cx=(a+c)/2; cy=(b+d)/2
    x=a+0.15*(c-a); letters=[]
    while x<c-0.15*(c-a)-8:
        L=[(x+i, cy+h/2-h*math.sin(math.pi*i/9)) for i in range(0,10)]
        letters.append(L); x+=13
    return letters
def erase(S, ink, w=2.2):
    H=hull(S); a,b,c,d=box(S)
    remove=set(); partial=set()
    for k,Q in enumerate(ink):
        inB=0; touched=False
        for (x,y) in Q:
            if inside_h(H,x,y,4):
                inB+=1
                if not touched and near_poly(S,x,y,8): touched=True
        if inB==0: continue
        f=inB/len(Q)
        if f>=0.6 or (touched and f>=0.3): remove.add(k)
        elif touched: remove.add(k); partial.add(k)
    if not remove: return 'no-hit',0,0
    cov=sum(1 for (x,y) in S[::2] if any(near_poly(ink[k],x,y,max(10,w*3)) for k in remove))/len(S[::2])
    if cov<0.2: return 'low-cov',round(cov,2),len(remove)
    return 'erased',round(cov,2),f"{len(remove-partial)}/{len(ink)}"
res={}
for pi,ss in enumerate(pages):
    for si,s in enumerate(ss):
        a=analyze(s)
        if not(isinstance(a,dict) and a['ok']): continue
        ink=words_under(s)
        if not ink: continue
        r=erase(s,ink); res.setdefault(r[0],[]).append((pi,si)+r[1:])
for k,v in res.items(): print(k,len(v)); [print('  ',x) for x in v[:40]] if k!='erased' else None
er=res.get('erased',[]); print('erased examples',er[:15])

def segx(p1,p2,p3,p4):
    d=(p2[0]-p1[0])*(p4[1]-p3[1])-(p2[1]-p1[1])*(p4[0]-p3[0])
    if abs(d)<1e-12: return False
    t=((p3[0]-p1[0])*(p4[1]-p3[1])-(p3[1]-p1[1])*(p4[0]-p3[0]))/d
    u=((p3[0]-p1[0])*(p2[1]-p1[1])-(p3[1]-p1[1])*(p2[0]-p1[0]))/d
    return 0<=t<=1 and 0<=u<=1
def crossings(S, ink):
    S2=S[::2]; n=0
    for Q in ink:
        qb=box(Q)
        for i in range(len(S2)-1):
            a,b=S2[i],S2[i+1]
            if max(a[0],b[0])<qb[0]-1 or min(a[0],b[0])>qb[2]+1 or max(a[1],b[1])<qb[1]-1 or min(a[1],b[1])>qb[3]+1: continue
            for j in range(len(Q)-1):
                if segx(a,b,Q[j],Q[j+1]): n+=1
    return n
cs=[]
for pi,ss in enumerate(pages):
    for si,s in enumerate(ss):
        a=analyze(s)
        if not(isinstance(a,dict) and a['ok']): continue
        ink=words_under(s); cs.append(crossings(s,ink))
cs.sort(); print('crossings over words (sorted):',cs[:20],'...')
# handwriting: 'm' right after a letter, cursive-joined
def arch(x0,y,h,w=9): return [(x0+i*w/9, y-h*math.sin(math.pi*i/9)) for i in range(10)]
prev=arch(100,200,12)
m=[(109,200)]+[(109+i, 200-12*abs(math.sin(math.pi*i/8))) for i in range(1,25)]
print('m after letter crossings:', crossings(m,[prev]))

ok=0; bad=[]
for pi,ss in enumerate(pages):
    for si,s in enumerate(ss):
        a=analyze(s)
        if not(isinstance(a,dict) and a['ok']): continue
        ink=words_under(s); r=erase(s,ink)
        if r[0]=='no-hit': bad.append((pi,si,'nohit')); continue
        cov=sum(1 for (x,y) in s[::2] if any(near_poly(Q,x,y,10) for Q in ink))/len(s[::2])
        cr=crossings(s,ink)
        if cov>=0.2 or cr>=3 or (cr>=2 and cov>=0.1): ok+=1
        else: bad.append((pi,si,round(cov,2),cr))
print('pass',ok,'fail',bad)
