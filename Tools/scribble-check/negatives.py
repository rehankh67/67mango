# Real handwriting (593 strokes, written in order): none of it should look like a scratch-out.
import json
exec(open('scrib.py').read().split("pages=json.load")[0])
H=[[tuple(p) for p in s] for s in json.load(open('handwriting.json'))]
bad=[k for k,s in enumerate(H) if len(s)>=8 and isinstance(analyze(s),dict) and analyze(s)['ok']]
print(len(bad),'handwriting strokes look like scribbles:',bad)
