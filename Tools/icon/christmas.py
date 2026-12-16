import math, random, re, sys
from PIL import Image
random.seed(int(sys.argv[1]) if len(sys.argv)>1 else 4)
base=open(sys.argv[5] if len(sys.argv)>5 else 'v14.svg').read()
mask=Image.open('v14.png').convert('L'); M=mask.load()
def black(x,y,r):
    for dx,dy in ((0,0),(r,0),(-r,0),(0,r),(0,-r),(r*.7,r*.7),(-r*.7,r*.7),(r*.7,-r*.7),(-r*.7,-r*.7)):
        X=int(x+dx); Y=int(y+dy)
        if not (0<=X<1024 and 0<=Y<1024) or M[X,Y]>100: return False
    return True
cols=['#ff3b30','#ffcc00','#34c759','#0a84ff','#ff9f0a','#ff375f']
# garlands: drooping strings across each layer of the tree (y at the middle, how far they sag, slight tilt with the tree)
def run(y):
    xs=[x for x in range(1024) if M[x,y]<100]
    # the black run around the trunk line
    c=min(xs,key=lambda x:abs(x-520)); l=c; r=c
    while l>0 and M[l-1,y]<100: l-=1
    while r<1023 and M[r+1,y]<100: r+=1
    return l,r
drapes=[]
for y,sag,tilt in ((282,10,-4),(400,16,-6),(530,20,-8),(665,24,-10),(790,26,-10)):
    l,r=run(y); drapes.append((y,l+16,r-16,sag,tilt))
print(drapes)
bulbs=[]; k=0
for (y,x0,x1,sag,tilt) in drapes:
    n=max(1,int((x1-x0)/34))
    for i in range(n+1):
        t=i/n; x=x0+(x1-x0)*t; yy=y+tilt*(t-0.5)*2+sag*4*t*(1-t)
        if black(x,yy,13): bulbs.append((x,yy,cols[k%len(cols)])); k+=1
# a few round ornaments hanging at the tips of the layers
# ornaments hang from the outer tip of each layer
PER=int(sys.argv[3]) if len(sys.argv)>3 else 2
src=open('/home/claude/67mango/Tools/icon-evergreen.svg').read()
dd=re.search(r'd="([^"]+)"',src).group(1)
allsub=[x_ for x_ in re.split(r'(?=M)',dd) if x_.strip()]
tiers=[(k,allsub[k]) for k in (0,2,3,5)]
oc=['#ff3b30','#ffcc00','#0a84ff','#34c759','#ff375f','#ff9f0a','#ffcc00','#ff3b30']; orn=[]; q=0
for k_,t in tiers:
    n=[float(v) for v in re.findall(r'-?\d+\.?\d*',t)]; P=list(zip(n[0::2],n[1::2]))
    for tip,inward in ((min(P),1),(max(P),-1)):
        orn.append((tip[0]+inward*9, tip[1]+24, oc[q%len(oc)])); q+=1
    # and a couple from the points of the layer's wavy underside
    lo=min(P)[0]; hi=max(P)[0]; m=len(P); low=[]
    for k in range(m):
        y=P[k][1]
        if all(y>=P[(k+d)%m][1] for d in range(-3,4)) and lo+60<P[k][0]<hi-60: low.append(P[k])
    low.sort(key=lambda p:-p[1]); picked=[]
    if k_==5: low.sort(key=lambda p:-p[0])     # second layer: just the right one (the top left was crowded)
    for p in low:
        if len(picked)>=(1 if k_==5 else PER): break
        if all(abs(p[0]-a[0])>110 for a in picked): picked.append(p)
    for p in picked:
        orn.append((p[0], p[1]+22, oc[q%len(oc)])); q+=1
# one at the very top, hanging under the pencil tip's layer
n_=[float(v) for v in re.findall(r'-?\d+\.?\d*',allsub[4])]; P4=list(zip(n_[0::2],n_[1::2]))
b4=max(P4[:25],key=lambda p:p[1]); orn.append((b4[0], b4[1]+22, '#34c759'))
# hand edits: drop the red one low on the left and the two at the very bottom, break up the line on the right,
# one more in the middle
def near(p,q,r=30): return (p[0]-q[0])**2+(p[1]-q[1])**2<r*r
drop=[(366,754),(638,620),(284,898),(440,888)]
orn=[o for o in orn if not any(near(o,d) for d in drop)]
n3=[float(v) for v in re.findall(r'-?\d+\.?\d*',allsub[3])]; P3=list(zip(n3[0::2],n3[1::2]))
mid=max([p for p in P3 if 470<p[0]<570],key=lambda p:p[1]); orn.append((mid[0],mid[1]+22,''))
# colours mixed up at random, never the same as a close neighbour (the right-hand one up top ends up blue)
pal_=['#ff3b30','#ffcc00','#0a84ff','#34c759','#ff375f','#ff9f0a','#bf5af2']
rng=random.Random(int(sys.argv[4]) if len(sys.argv)>4 else 3); out=[]
for o in orn:
    if near(o,(610,498)): out.append((o[0],o[1],'#0a84ff')); continue
    opts=[c for c in pal_ if all(not near(o,p,190) or p[2]!=c for p in out)] or pal_
    used={c:sum(1 for p in out if p[2]==c) for c in opts}; least=min(used.values())
    out.append((o[0],o[1],rng.choice([c for c in opts if used[c]==least])))   # spread the colours around
orn=out
print([(round(a),round(b),c) for a,b,c in orn])
defs=[]; g=[]
for i,c in enumerate(sorted(set(cols+[o[2] for o in orn]))):
    defs.append(f'<radialGradient id="g{i}"><stop offset="0" stop-color="{c}" stop-opacity="0.75"/><stop offset="1" stop-color="{c}" stop-opacity="0"/></radialGradient>')
gid={c:i for i,c in enumerate(sorted(set(cols+[o[2] for o in orn])))}
# ornaments on the tree: round baubles with a little cap, spread over the layers
spots=[]
cand=[(cx_,cy_) for cy_ in range(250,880,6) for cx_ in range(180,860,6)]
random.shuffle(cand)
for (px,py) in cand:
    if len(spots)>=int(sys.argv[2]) if len(sys.argv)>2 else 15: break
    if not black(px,py,20): continue
    if py<235: continue
    if any((px-a)**2+(py-b)**2<85**2 for a,b,_ in spots+orn): continue
    spots.append((px,py,cols[len(spots)%len(cols)]))
for px,py,c in []:   # none on the inside of the tree (looked bad)
    r=random.choice((11,12,13,14))
    g.append(f'<rect x="{px-4:.1f}" y="{py-r-5:.1f}" width="8" height="6" rx="1.5" fill="#c9a227"/>')
    g.append(f'<circle cx="{px:.1f}" cy="{py:.1f}" r="{r}" fill="{c}"/><circle cx="{px-r*0.35:.1f}" cy="{py-r*0.35:.1f}" r="{r*0.25:.1f}" fill="#ffffff" opacity="0.7"/>')
for x,y,c in orn:
    g.append(f'<line x1="{x:.1f}" y1="{y-24:.1f}" x2="{x:.1f}" y2="{y-16:.1f}" stroke="#000" stroke-width="3"/><rect x="{x-4:.1f}" y="{y-18:.1f}" width="8" height="6" rx="1.5" fill="#c9a227"/>')
    g.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="13" fill="{c}"/><circle cx="{x-4:.1f}" cy="{y-4:.1f}" r="3.5" fill="#ffffff" opacity="0.75"/>')
# snow on the ground
svg=base.replace('</svg>','<defs>'+''.join(defs)+'</defs>'+''.join(g)+'</svg>')
open('xmas8.svg','w').write(svg)
print(len(bulbs),'bulbs')
