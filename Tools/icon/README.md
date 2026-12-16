# App icons
- `pencil.py` → `../icon-pencil.svg` (the everyday icon): the evergreen (`../icon-evergreen.svg`) with a scalloped cut
  near the top (the pencil's lead) and the stump as an eraser. Made with:
  `python3 pencil.py 214 13 v14.svg 3 7 0.8 1.22 870` (cut y, cut thickness, out, bumps, bump depth, bump shape, stump width, eraser line y).
- `christmas.py` → `../icon-christmas.svg`: the same tree with ornaments hanging from the layer tips and undersides
  (needs v14.svg/v14.png rendered next to it). `python3 christmas.py 7 14 2 5`.
- Render: `rsvg-convert -w 1024 -h 1024 -b white X.svg -o X.png`, saved as RGB (no alpha) into
  `SuperiorNotes/Assets.xcassets/AppIcon[Christmas].appiconset/icon-1024.png`.
- `SeasonIcon` switches to AppIconChristmas Dec 1–25 and back after (iOS shows a short note each time it changes).
