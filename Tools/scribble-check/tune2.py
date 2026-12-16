import json,glob,sys,math,random,pickle,os
sys.path.insert(0,'.'); import port as geo, synth
# fixed positives
if not os.path.exists('/tmp/pdfs/pos.pkl'):
    random.seed(5); W=json.load(open('/tmp/pdfs/words.json')); POS=[]
    for f,pi,grp,box in W:
        for st in synth.STYLES:
            P=synth.real_on(box) if st=='real' else synth.gen(st,box)
            POS.append((st,f,pi,P))
    pickle.dump(POS,open('/tmp/pdfs/pos.pkl','wb'))
POS=pickle.load(open('/tmp/pdfs/pos.pkl','rb'))
INK={}
def ink(f,pi):
    if f not in INK: INK[f]=[[[tuple(p) for p in s] for s in pg] for pg in json.load(open('/tmp/nb/'+f))]
    return INK[f][pi]
def poolfor(ss,P,upto=None):
    b=geo.box(P); n=len(ss) if upto is None else upto
    return [k for k in range(n) if not (geo.bb(ss[k])[2]<b[0]-6 or geo.bb(ss[k])[0]>b[2]+6 or geo.bb(ss[k])[3]<b[1]-6 or geo.bb(ss[k])[1]>b[3]+6)]
def pos_eval(prm):
    res={}
    for st,f,pi,P in POS:
        ss=ink(f,pi); r=res.setdefault(st,[0,0])
        r[1]+=1
        k=geo.kind_new(P,prm) if prm.get('v2') else ('strong' if geo.isScribble_new(P,prm) else None)
        if k and (geo.erase_v2(P,ss,poolfor(ss,P),prm,k) if prm.get('v2') else geo.erase_new(P,ss,poolfor(ss,P),prm)): r[0]+=1
    return res
def neg_eval(prm):
    fp=[]; n=0
    for f in sorted(os.path.basename(x) for x in glob.glob('/tmp/nb/*.json')):
        for pi,ss in enumerate(INK.get(f) or [ [[tuple(p) for p in s] for s in pg] for pg in json.load(open('/tmp/nb/'+f))]):
            INK.setdefault(f,None)
            for i,s in enumerate(ss):
                n+=1
                if len(s)<8: continue
                k=geo.kind_new(s,prm) if prm.get('v2') else ('strong' if geo.isScribble_new(s,prm) else None)
                if not k: continue
                if (geo.erase_v2(s,ss,poolfor(ss,s,i),prm,k) if prm.get('v2') else geo.erase_new(s,ss,poolfor(ss,s,i),prm)): fp.append((f,pi,i))
    return n,fp
BASE=dict(floor=12,useturns=False,loopyMax=4,rel=1.5,relLegs=99,rel2=1.5)
if __name__=='__main__':
    for name,prm in json.loads(sys.argv[1]).items():
        p=dict(BASE); p.update(prm)
        pr=pos_eval(p); n,fp=neg_eval(p)
        tot=sum(v[0] for v in pr.values()); all_=sum(v[1] for v in pr.values())
        print(f"{name:10s} erased {tot}/{all_} ", ' '.join(f"{k}:{v[0]}" for k,v in pr.items()), f"| false erases {len(fp)}/{n}")
        json.dump(fp,open(f'/tmp/pdfs/fp_{name}.json','w'))
