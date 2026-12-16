import re, sys, math
src=open('/home/claude/67mango/Tools/icon-evergreen.svg').read()
d=re.search(r'd="([^"]+)"',src).group(1)
subs=[x for x in re.split(r'(?=M)',d) if x.strip()]
def P(sp):
    n=[float(v) for v in re.findall(r'-?\d+\.?\d*',sp)]; return list(zip(n[0::2],n[1::2]))
top=P(subs[4]); trunk=P(subs[1])
cx=514.0
def tw(y):  # trunk half-width at the narrow top
    return 24.0
trunk=[(cx+(x-cx)*(1-0.10*max(0,(y-845)/(924-845))),y) for x,y in trunk]
K=float(sys.argv[7]) if len(sys.argv)>7 else 1.0   # stump size, grown from its top
trunk=[(cx+(x-cx)*K, y) for x,y in trunk]   # wider, same height
subs[1]="M"+" ".join(f"{x:.1f},{y:.1f}" for x,y in trunk)+"Z"
d="".join(subs)
right=top[24:34]        # right edge, bottom → apex
left=top[34:]+[top[0]]  # left edge, apex → bottom
def xat(edge,y):
    for (x0,y0),(x1,y1) in zip(edge,edge[1:]):
        if (y0-y)*(y1-y)<=0 and y0!=y1: return x0+(x1-x0)*(y-y0)/(y1-y0)
    return None
cut=float(sys.argv[1]) if len(sys.argv)>1 else 168
th=float(sys.argv[2]) if len(sys.argv)>2 else 7
white=[]
# the slice: a thin band across the spire, curved like where the lead meets the shaved wood
# the slice: scalloped like the edge where a pencil's shaved wood meets its paint (bumps bulge toward the body)
el=xat(left,cut); er=xat(right,cut); lobes=int(sys.argv[4]) if len(sys.argv)>4 else 2; A=float(sys.argv[5]) if len(sys.argv)>5 else 7
SH=float(sys.argv[6]) if len(sys.argv)>6 else 1.0
def sy(x):
    if x<=el or x>=er: return cut
    return cut+A*abs(math.sin(math.pi*lobes*(x-el)/(er-el)))**SH
xs=[el-30+i*0.5 for i in range(int((er-el+60)/0.5)+1)]
upper=[(x,sy(x)-th/2) for x in xs]; lower=[(x,sy(x)+th/2) for x in xs][::-1]
white.append("M"+" ".join(f"{x:.1f},{y:.1f}" for x,y in upper+lower)+"Z")
# shading: thin tapered facet lines running down from the slice, like a sharpened pencil's cut faces
def facet(f, y0, y1, w0):
    a=[];b=[]
    n=24
    for i in range(n+1):
        y=y0+(y1-y0)*i/n
        l=xat(left,y); r=xat(right,y)
        if l is None or r is None: continue
        x=l+(r-l)*f; hw=w0*(1-i/n)**1.2/2
        a.append((x-hw,y)); b.append((x+hw,y))
    pts=a+b[::-1]
    return "M"+" ".join(f"{x:.1f},{y:.1f}" for x,y in pts)+"Z"
y0=cut+th+5

def edge_strip(inset, y0, y1, w0):
    a=[];b=[]; n=40
    for i in range(n+1):
        y=y0+(y1-y0)*i/n
        l=xat(left,y)
        if l is None: continue
        x=l+inset; hw=w0*(1-i/n)**1.1/2
        a.append((x-hw,y)); b.append((x+hw,y))
    pts=a+b[::-1]
    return "M"+" ".join(f"{x:.1f},{y:.1f}" for x,y in pts)+"Z"
# two streaks, like the reference: each starts at a point of the scallop and runs down the spire with it
def streak(f, y0, y1, w0, w1):
    a=[];b=[]; n=40
    for i in range(n+1):
        y=y0+(y1-y0)*i/n
        l=xat(left,y); r=xat(right,y)
        if l is None or r is None: continue
        t=i/n; x=l+(r-l)*f; hw=(w0+(w1-w0)*t**1.5)/2
        a.append((x-hw,y)); b.append((x+hw,y))
    pts=a+b[::-1]
    return "M"+" ".join(f"{x:.1f},{y:.1f}" for x,y in pts)+"Z"
# eraser: the stump keeps its shape; one band near the top marks the metal ring, one fine line the rubber's edge
tx0,tx1=min(x for x,_ in trunk)-10,max(x for x,_ in trunk)+10
ey=float(sys.argv[8]) if len(sys.argv)>8 else 870; eh=13   # one line, as thick as the gaps between the layers
white.append(f"M{tx0},{ey:.1f} H{tx1} V{ey+eh:.1f} H{tx0} Z")
svg=f'''<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
<path fill="#000000" fill-rule="evenodd" d="{d}"/>
<path fill="#ffffff" d="{' '.join(white)}"/>
</svg>'''
open(sys.argv[3] if len(sys.argv)>3 else 'icon-pencil2.svg','w').write(svg)
