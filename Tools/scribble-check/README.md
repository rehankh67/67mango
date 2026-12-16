Real scratch-outs (83 strokes, drawn on iPad, Dec 1 2026), pulled from an exported PDF as centre lines in page units.
`python3 scrib.py` runs the shape test on each; `python3 sim.py` puts a fake word under each and runs the erase gate.
Keep these in sync with Geo.isScribble / scribbleCut / coverage / crossings when tuning.
`handwriting.json` is a page of real handwriting (letters, words, numbers, symbols); `python3 negatives.py` checks none of it looks like a scratch-out.
`python3 tune.py` is the full check the app's rules were tuned with: handwriting written next to/over other letters must erase nothing, scribbles over a word must erase it, at half, normal and double size.

## Dec 16: tuned on the user's own notebooks
"Scribble to erase never works" (build 238). The rules were re-tuned on his real ink instead of fake words:
- `pdf_strokes.py file.pdf out.json` turns a notebook exported by the app (export_notebook) back into pen strokes
  in page units (each stroke is drawn as a chain of quads; the centre line is rebuilt exactly).
  Put the `.json` files in `/tmp/nb/` (notebook data is NOT committed: the repo is public).
- `synth.py` finds real words on those pages and draws scratch-outs over them (up-down zigzag, side-to-side sweeps,
  loops, scrubbing, tight zigzag, hatching, and the 83 real scribbles fitted to the word): run it once to make
  `/tmp/pdfs/words.json`.
- `port.py` is the Swift logic in Python: `isScribble_old`/`erase_old` = build 238, `kind_new`/`erase_v2` = now.
- `tune2.py '{"name": {params}}'` scores a rule set: scratch-outs erased, and every stroke in the notebooks
  checked against the ink already under it (anything it would erase is a misfire unless it's a leftover scratch-out).
  Today's rules: `{"v2":true,"relLegs":4,"rel2":0.9,"lcr":5,"lcov":0.5,"fewcr":3,"floor":10,"cutonly":3,"sure":0.85,"surecr":5,"retrace":1}`.

Result (16 notebooks, 48,556 strokes; 1,750 scratch-outs over real words):
build 238 erased 1,250 (71%) and would misfire on ~15 written strokes (Σ, M, W across a line);
now 1,645 (94%), 2–5 misfires, and it also takes 10 scratch-outs he had left on pages. `handwriting.json` still erases nothing at ½×, 1×, 2×.
