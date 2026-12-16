# PDF exported by Superior Notes -> pen strokes as centre lines, in page units (800 wide, y down).
import pypdf, re, sys, json, math
NUM=r'-?(?:\d+\.?\d*|\.\d+)(?:[eE]-?\d+)?'
TOK=re.compile(r'(/[^\s/\[\]()<>]+|'+NUM+r'|[A-Za-z\*\']+|\[|\])')
def parse(data):
    data=re.sub(r'\((?:\\.|[^\\)])*\)',' ',data); data=re.sub(r'<[0-9A-Fa-f\s]*>',' ',data)
    toks=TOK.findall(data); st=[]; out=[]
    for t in toks:
        if t[0].isalpha() or t in ("'",'*'):
            out.append((t,st)); st=[]
        else: st.append(t)
    return out
def strokes_from(ops, scale, H):
    subs=[]; cur=None; out=[]; fill=None; ctm=None; stroked=[]
    for op,a in ops:
        if op=='sc': fill=tuple(float(x) for x in a if x[0] not in '/[]')
        elif op=='cm' and len(a)==6: ctm=[float(x) for x in a]
        elif op=='Q': ctm=None
        elif op=='m' and len(a)>=2: cur=[('m',float(a[0]),float(a[1]))]
        elif op=='l' and len(a)>=2 and cur is not None: cur.append(('l',float(a[0]),float(a[1])))
        elif op=='c' and len(a)>=6 and cur is not None: cur.append(('c',float(a[4]),float(a[5])))
        elif op=='h':
            if cur: subs.append(cur)
            cur=None
        elif op=='S':
            if cur and ctm and abs(ctm[0]-scale)<1e-3:   # short strokes drawn as lines, already in page units
                stroked.append([(p[1],p[2]) for p in cur])
            cur=None; subs=[]
        elif op in ('f','f*'):
            if cur: subs.append(cur); cur=None
            quads=[q for q in subs if len(q)==4 and all(t=='l' for t,_,_ in q[1:])]
            if fill and abs(fill[0]-0.851)<0.01: quads=[]          # dot grid
            if len(quads)>=2:
                C=[((quads[0][0][1]+quads[0][3][1])/2,(quads[0][0][2]+quads[0][3][2])/2)]
                for q in quads: C.append(((q[1][1]+q[2][1])/2,(q[1][2]+q[2][2])/2))
                out.append([(round(x/scale,2),round((H-y)/scale,2)) for x,y in C])
            subs=[]
        elif op=='n': subs=[]; cur=None
    return out+[[(round(x,2),round(y,2)) for x,y in st] for st in stroked if len(st)>=2]
def extract(path):
    r=pypdf.PdfReader(path); pages=[]
    for p in r.pages:
        W=float(p.mediabox.width); H=float(p.mediabox.height); scale=W/800
        ops=parse(p.get_contents().get_data().decode('latin1'))
        pages.append(strokes_from(ops,scale,H))
    return pages
if __name__=='__main__':
    pages=extract(sys.argv[1]); print([len(p) for p in pages])
    if len(sys.argv)>2: json.dump(pages,open(sys.argv[2],'w'))
