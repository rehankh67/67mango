Real scratch-outs (83 strokes, drawn on iPad, Dec 1 2026), pulled from an exported PDF as centre lines in page units.
`python3 scrib.py` runs the shape test on each; `python3 sim.py` puts a fake word under each and runs the erase gate.
Keep these in sync with Geo.isScribble / scribbleCut / coverage / crossings when tuning.
`handwriting.json` is a page of real handwriting (letters, words, numbers, symbols); `python3 negatives.py` checks none of it looks like a scratch-out.
`python3 tune.py` is the full check the app's rules were tuned with: handwriting written next to/over other letters must erase nothing, scribbles over a word must erase it, at half, normal and double size.
