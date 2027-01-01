# Superior Notes: history

What was changed when, and why, round by round (moved out of HANDOFF.md, unchanged). Nothing here needs reading to start
work; search it when something looks odd, before undoing it. Newest last. Some things described here were replaced since.

## Recent changes (build 149, version 1.1)
- Eraser: tapping it while selected opens size/mode; hold no longer swallows the next tap; "go back to pen" is a setting.
- Lassoing part of a PDF with no ink is a picture (copy/share/add); PDF text copy is in its ⋯ menu; "Copy picture of this area" for ink selections.
- Stronger single glass tint, also inside popovers; capsule tool highlight; sliding tab highlight; "Move pages freely" (half a screen of room each side, setting on by default).
- Gestures: two/three-finger double tap and hold with many actions; Use AI master switch; Settings reworded with descriptions; Performance & Battery page.

## Build after 149 (Dec 8)
- Glass: Apple's plain glass everywhere, no nesting (see design rules). Check how bars read over white pages.
- Toolbars: any number (`ToolState.toolbars`, ids `railN`, migrated from the old `railItems` with "|"). "presets" is one item in one toolbar (the old code put presets after the last tool of each toolbar: the duplicate bug). Arrange mode: badge on each toolbar opens `ToolbarEditor` (add/remove/reorder/move/delete), plus New toolbar and Pencil ring buttons. More menu → "Edit toolbars" starts arranging.
- Presets: tap the active preset (or hold → Edit…) to edit it in place (`PresetEditor`: name, colour, size, style); hold for Update / Move / Delete; up to 12 each.
- Last brush: the settings loader had pen/hl/eraser decoding inside a comment, so they reset every launch. Fixed.
- Pencil tool removed (old pencil strokes still render). `Settings.tool == "pencil"` migrates to pen.
- Finger: tap no longer selects ink; hold (0.4 s) selects shapes, pictures, text boxes ("Selects anything" in Gestures also selects any ink); hold on empty paper = page menu; no finger lasso.
- AI/index panel slides from the side it's arranged on (the aiSide setting is gone).
- Ink is always sharp: the live layer covers only the visible part of each page at full resolution for the zoom (it was capped at 2×, 1× in Lighter mode).
- Saving (`NotebookFile`): write-then-swap with `notebook.bak.json`; unreadable file → backup; nothing readable → marked broken and never saved over; lossy decode skips only bad items and keeps a copy aside; `journal.json` of changed pages every ≤5 s, applied on next open. Editor saves 2.5 s after a pause and at least every 20 s while writing.
- Side window: menu lists the group's items, other tabs, recent; Swap with main / Open on main screen; opens the group's PDF by default.
- Tab drag: onto a tab (reorder + join its group / leave a group), onto a group name, onto the side-window button or right of the page (side window), onto the page (close, with Undo).
- Pencil ring only opens in one window at a time.

## Round 2 (Dec 8, after build 150)
- Crash (TestFlight, iPad Pro 12.9" 3rd gen, build 149): SwiftUI's main-thread check fired in CAImageProviderThread — a CA commit on the tile-drawing thread laid out SwiftUI. `PageTiles.draw` now reads only lock-protected copies (`drawWidth`, `onDrawn`), never the view.
- Black squares: `PageView` is white and has `under` (a ~520 px picture of the page, only while on screen) beneath the tiles; tile zoom levels follow maxZoom, at most 4× on <6 GB iPads.
- Memory: side-window pages free on scroll-out (≤1400 px); saves stream page by page (`writeStreaming`, self-checked once per launch, falls back to one-block encode); PDF words read near the opening page and as you reach pages; one open PDFDocument in `PDFText`.
- Lag: switching tabs / leaving the app saves in the background (`saveNow`); opening a notebook waits on the save queue first so it never reads an older copy.
- Pages (`Editor/PageOps.swift`): `rearrange` keeps index/comments with their pages; move/duplicate/delete several; `insertPDF` joins a PDF onto source.pdf (`PDFMerge`) and inserts its pages (Undo removes them). Index → Pages: drag to reorder, Select, + Page, + PDF, per-page menu. Also in the hold-on-paper menu, More → Page, library item menu (Add PDF pages), tab menu (groups, show in library).
- Toolbar buttons are tappable across their whole cell (Pencil taps were missing the small icon frames).

## Round 3 (Dec 8 evening)
- One window: `UIApplicationSupportsMultipleScenes: false` (opening files from other apps reused to spawn new windows).
- Toolbars are inside one `GlassEffectContainer(spacing: 0)` in BarGrid (they looked different shades as separate glass).
- Tab bar floats over the page (`ui.tabTop/tabBottom`; canvas `railPad` adds it; BarGrid/PeekLayer are padded below it). Library header is a `safeAreaBar` over the grid.
- Arrange mode (`Editor/Arrange.swift`): toolbars show their buttons as `BarChip`s; hold a button then drag it into a toolbar (`BarDrop`), back to the `ArrangeTray` (removes), or onto empty grid (`GridDrop` → new 1×1 toolbar). Quick drag moves a bar (`moveGesture`, min 10 pt); corner resizes. `@GestureState dragging` ends a cancelled drag (the stuck green outline). Done removes empty toolbars. The badge/ToolbarEditor popover is no longer used.
- Presets reorder by drag (`PresetDrag`/`PresetDrop`) in the toolbar and brush options.
- Graph panel: `SidePlace` sits past the toolbars on that side, below the tab bar, scrolls if taller than the screen; custom equations use `MathKeypad` (no system keyboard).
- Selections dropped over another page move there (`moveSelection`); paste lands on the page in view (Duplicate stays beside the original).
- Index Pages: pick circles instead of a Select mode, pick bar (move/duplicate/copy to/paper/delete), + between pages, 1–2 columns, titles and bookmarks on thumbnails. Drag pages: within the list (move), onto a tab / group name / side window (copy, `PageTransfer`), into other apps (PDF).
- Insert PDF opens `PDFChooser`: library PDFs first (searchable), or Files.
- Groups: tapping a group's name in the tab bar opens `GroupPanel` (everything in it, open/close, add, customize, open all); "Move to group" shows colours (`GroupDot`); explorer: groups tinted, tap opens the group, drag items onto folders/groups.
- Siri: the app has no Siri code; any "Ask Siri" is iOS's own menu item.

## Round 4 (Dec 11)
- **Problem reports**: a ladybug button in the library header and the tab bar (every screen). It sends what you write, a screenshot, and app state (build, device, memory, screen, page-view diagnostics) to `POST /report` on the connector worker. Reports from every tester land in one store (newest 300) that only Rehan's connector key can read:
  `GET /reports/<key>` (list), `GET /reports/<key>/<id>/shot` (JPEG), `DELETE /reports/<key>/<id>`. The key is the one in the Superior Notes connector's upload URL; the store is already claimed by it (`POST /reports/<key>/claim`). Never put the key in the repo. To check reports: curl the list, look at screenshots, then delete what's handled.
- Less space above the first page (no half-screen top inset; toolbars pad by the tab bar height).
- Scroll freeze: tiles that drew before their width was known stayed white (fixed: width tracks frame/bounds, draw retries). `CanvasView.heal()` runs on every touch and undoes stuck states (bad zoom/offset, keyboard inset with no text box, scrolling off, hidden content). `diagnostics` goes into reports — if it happens again, ask for a report from that screen.
- Presets: brush panel has "Save this brush" / "Saved", and an Edit list (drag handles to reorder, swipe to delete, rename). Toolbar preset menu: Earlier / Later, Arrange presets…. The system drag on toolbar presets was removed (it fought the context menu).
- Toolbar arranging: only one gesture moves a bar at a time (hold-drag vs drag vs resize corner); the dotted target outline only shows while a finger is moving a bar.
- Pencil ring editor (`UI/RingEditor.swift`): the ring drawn as it looks; drag items from the tray onto it (lands where dropped), drag around to reorder, drag off to remove, tap a tray item to add. `QuickFace` is the shared item look. `ToolbarCustomizer` is now unused.

## Memory and the renderer (Dec 11, round 4b)
- **Page tiles are no longer CATiledLayer.** `PageTiles` (Editor/CanvasView.swift) keeps plain `CALayer` tiles (256 px) drawn off the main thread (`OperationQueue`, 2–4 at once, nearest the screen middle first) at the exact screen resolution for the zoom. A tile being redrawn keeps its old bitmap until the new one is ready (never blank). After a zoom, old tiles stay underneath, scaled, until the new ones cover them. Mid-pinch, tiles redraw whenever the zoom is 15% off what they were drawn at. Only the page area on screen plus 25% above and below (10% in Lighter mode) has tiles; everything else is freed at once. `CanvasView.updateTiles(pinching:)` drives it from scroll/zoom/layout.
  Why: CATiledLayer blanked tiles on every zoom-level change and every stroke (the small page picture showed through: the blur), drew at power-of-two levels, and kept tiles of every page and level ever shown.
- **Live layer** is only as big as what it's drawing (`LiveLayer.need()`, snapped to a 96 pt grid, inside `limit` = screen area). It was a full screenful at full resolution whenever anything was on it.
- `relieveMemory()` (Services/Awake.swift) = `malloc_zone_pressure_relief`: runs after reading/saving a notebook, the journal, closing, and memory warnings. The allocator otherwise kept ~50 MB of freed JSON work counted against the app.
- `DocHost` builds its `EditorController` inside the `StateObject` autoclosure. It used to build one on every view rebuild, and each one decoded the whole notebook from disk (≈13 MB and a lot of CPU on every rebuild). Never create one outside that closure.
- Profile result (Dec 11, sims): notebook open and scrolled 119–133 → 39–40 MB; back at 1× after zoom 87–154 → 40–58; peak 155–164 → 77–97; sharp at 16 ms after a pinch: 45% → ~95–100%. Floor with no UI 17 MB, library 28 MB.
- Index thumbnails are drawn at the size shown (64 px steps); caches: PageThumb 40 MB, DocThumb 24 MB.
- **Memory profile**: commit message containing `[mem]` runs the `mem` CI job (`App/MemProfile.swift`, `-SNSnap memprofile` and `membare`) on two iPad simulators and uploads `mem/report.txt`: floor, each step's footprint and peak, per-part costs, tile memory in screenfuls, and on-screen sharpness right after a pinch. Run it after any change to drawing or caching. If the `mem` job sits queued 15 min it gets cancelled (runner busy with TestFlight): `gh run rerun <id> --failed`.

## Battery / performance (Dec 11, round 4c)
- `App/CPUProfile.swift` (`-SNSnap cpuprofile`, runs in the `[mem]` job): CPU %, main-thread %, wakeups/s per step and section times from `Energy` (`Energy.begin/end` labels: Drawing pages, of which ink/paper, Live ink, Journal, Saving, PDF copy, Reading notebook file, bookkeeping). The memory sampler is off for this run (it woke the app 50×/s).
- Saving: each pause writes only the changed pages (journal, which now always holds *every* page changed since the last full save — it used to hold only the newest, so a crash could drop earlier edits). The full file is rewritten after 30 s idle (max 60 s), at once for page add/delete/move (`structural`) and within 2.5 s for changes the journal can't hold (comments, index, chat, marks: `metaPending`). Tab switch / background / close save immediately, and only if `rev` changed (`savedRev`).
- Closing / backgrounding: thumbnail, PDF copy and handwriting reading only when something changed (`exportedRev`, `thumbRev`); PDF copy on backgrounding at most every 5 min (always on close); no re-read of the file for the PDF copy. A missing/stale PDF copy is made on the first close.
- New pen strokes are drawn over the tile's existing bitmap (`PageTiles.addInk` → `renderAdding`); highlighters and see-through pens redraw the tile.
- Mid-pinch tile redraws only when the pinch has slowed (`pinchRate < 0.9`/s) and only the visible area.
- Points are rounded to 0.01 page unit on read/save (`Page.compact()`): files 2.5× smaller.
- Tiles overlap by 3 px (1 px still showed seams on device) and aren't opaque.
- Profile (sims): idle 0.0% CPU / ~0.5 wakeups/s; writing ~7% (main 0.7 ms/frame); scrolling ~25–30% (tile drawing, ink is 75% of it); pinch ~65% (was ~105%); a writing pause ~5 ms (was 110–185 ms, scales with notebook size); opening ~0.5 s decoding JSON (one-off); PDF copy ~2.8 s per changed 24-page notebook.

## Marker, live ink, benchmark (Dec 11, round 5, build 186+)
- Live ink (`LiveLayer`) draws into its own exact-pixel CGContext bitmap and sets `layer.contents` (same path as the tiles). UIKit's `draw(_:)` came out soft on the iPad while drawing. `paint(_:)` is the old draw; `invalidate` collects dirty rects; parking drops the bitmap.
- Marker brush (`"marker"`, `ToolState.mk`, presets `Presets.mk`): round or chisel tip at a fixed angle (no tilt), grain + dry streaks (`MarkerDraw`, seeded by stroke id). Can be drawn beside the page (`PageView.reach`, `outside` tile layer, `renderOutside`). Left out of PDF exports unless "Include in exports" (`MarkerExport.on`), and then only the on-page part. Layer order: paper → highlighter → marker → pen. No hold-to-shape. Claude/MCP reading of marker ink: later, with the MCP rehaul.
- Pen presets edit pressure, smoothing and tapered ends.
- Engineering paper: measured layout (`ENG`) with the original cream/green colours, for all notebooks.
- Benchmark (Settings → Performance → Benchmark, 5–60 min): throwaway 24-page notebook, loops scroll/pinch/write/undo, reports CPU % and battery used. For comparing against GoodNotes by hand (can't run GoodNotes in CI).
- Profile sharpness check (`inkWhileDrawing`): pen-down vs kept 94–100% at 1.0/1.6/2.4×.

## Builds (Dec 11)
- A push only compiles (plus test jobs by tag). TestFlight uploads email every tester, so they happen only with `[ship]` in the commit message or a manual run with `ship` checked: once per batch of fixes, never per fix.
- Tile seams, real cause: a tile bitmap starts black and only `rect × scale` was filled, so at fractional sizes the opaque edge pixel kept part of that black and covered the neighbour. `tileContext` now maps the rect onto every pixel (edge to edge) and fills white first. The profile's `seamCheck` measures edge pixels on blank paper.
- Setting "Double-tap for one stroke" (`tapTwice`): double-tap an ink tool or the eraser → `ed.oneShot` remembers the tool before; `inkEnded` calls `endOneShot()`.

## Round 6 (Dec 12): no lost work, graphs, connector, settings
- **One writer per notebook.** `NotebookFile.queue` is the only queue that writes notebook files (editor saves, journal, Claude's edits, copied/appended pages). `NotebookFile.update(u) { nb in … }` = read-change-save a closed notebook in order. Pages for a closed notebook go through `PDFMerge.addPages` (decides on the main thread: open editor gets them with undo, else `update`). Opening a notebook retires any other live editor on it (flush, `gone`, `viewOnly`) before reading.
- **Versions.** `NotebookFile.snapshot` after a save: lzfse copy of notebook.json in `versions/<ms>-<pages>.lzfse`, at most every 15 min; `prune` keeps all from 2 h, one per hour to 2 days, one per day to `keepDays` (setting 7/30/90). Restore: `ed.restoreVersion` (one Undo step, current state forced to a version first), `lib.restoreClosed`, `lib.versionCopy`. UI: notebook ⋯ menu → Versions, library item menu → Versions…
- **Graphs.** ShapeGeo gained ticks, grid, xname/yname, fs (axes) and deg, eqLabel, keyPts, kp, la (curves). Every re-plot goes through `Plots.place` (pts + label/key-point positions). `Plots.gen` cuts each step at the graph's edges and skips steps whose middle is far from their ends (asymptotes). Keypad = token list with a cursor; x² inserts `^(2)`. Graph panel lists its curves and has + Equation (`ed.addCurve`, `eqTyping` opens the keypad). Defaults in `GraphPrefs` (Settings → Shapes & Graphs).
- **Connector.** New tools in Services/Tools2.swift (`Tools.more`): get_state, list_items, edit_items, edit_text, insert_image, page ops, notebook/folder ops, redo, set_tool, zoom, bookmarks/index, draw_graph, plot_equation, versions, get/set_settings (`SettingsDocs.about`; hidden and locked keys). `Tools.guide` is sent in the hello and served as the MCP instructions by the worker. Remote reconnects when the link goes quiet for 70 s; stale socket callbacks are ignored.
- **Settings.** `Pk` = picker with a gray line; footers only for longer explanations. New: page spacing, page shadow, zoom gesture level, version retention, graph defaults.
- Tests in LogicTests for all of the above (`[tests]`).

## Round 7 (Dec 12, early): eraser back, hold fix, shading, locks, tape, laser
- Eraser option "Back to my tool after erasing" (`er.back`), via `ed.endOneShot()` at stroke end.
- Hold to select: `tap.require(toFail: hold)` so the lift after a hold isn't a tap that closes the shape.
- Scribble in a graph shades the enclosed area: stroke kind "fill" (seed in graph units in geo x0/y0), `Plots.placeFill` (column march between the same two boundaries), `Plots.refill/refillAll` wherever curves are re-placed. Setting `graph.scribbleFill`.
- Locks (Services/Locks.swift): `t.locked` ids (folders cover their contents), `Locks.blocked(id)` gates DocHost, RefView, DocThumb, library descriptions, search, Claude tools, export-everything, PDF copy and thumbnails. Unlock with LocalAuthentication; relocks on background. `locked` is hidden from set_settings.
- Tape tool ("tape", `t.tp`, `tpPat`, `tpHide`): drawn last (`TapeDraw`), `Snap.open/cover`, tap toggles `ed.tapeOpen`, Pencil hover peeks (`tapePeek`), studying covers Answer-colour highlights. Never exported; incremental tile drawing is skipped on pages with tape.
- Laser ("laser"): never committed; `LiveLayer.addLaser` fades lines (0.7 s hold + 0.9 s fade), hover dot. Tape and laser aren't in the default toolbar (Edit toolbars).

## Round 8 (Dec 12): encrypted locks, reveal card, magnifier, whiteboards, video
- **Locked = encrypted.** Model/Vault.swift: AES-GCM, key in the Keychain (synced, no userPresence on purpose: Face ID gates the app; a device-only key would lose notebooks). Sealed packages have a `.sealed` marker; content files (notebook.json/.bak, journal, source.pdf, text.json, images, versions) are encrypted; ocr.json/ai.json/thumb.png are deleted and never written while sealed. Reads fall back to plain bytes, writes never write plaintext into a sealed package. `Locks.reconcile()` keeps "encrypted exactly when locked" (needs the key, so it runs after unlock). Anything that reads package files directly must go through `Vault.read/write/copy` or `NotebookFile.pdf/pdfKit/image`.
- **Reveal card** (tape panel and ⋯ menu): a paper-coloured card under the writing; tap it for the next step (stops between rows of ink, `ed.revealStops`), drag to move, × to close; moves on to the next page.
- **Magnifier** (⋯ menu or toolbar item "magnifier"): bottom panel = `MirrorHost` on a box (`ed.mag`). The box follows the latest stroke (`magFollow`: right past 80% width, back past 5%, vertical outside 18–82%, snaps to paper rows `ed.rows`), can be dragged on the page, pinch in the panel sets its size. Not with a second editor open.
- **Whiteboards** (library "New whiteboard"): `nb.board`, one page, `page.bs` = scale (pens, eraser, text all divide by `ed.unit(i)`; the view opens zoomed to bs). Writing near an edge grows it (`EditorController.grown`, pure and tested): down/up add W/4 (up shifts everything), sideways shrinks everything ×0.8 and raises bs so it looks the same; one structural Undo step (frames included). No pull-to-add. Export: ⋯ → Export pages: frames (`nb.frames`, BoardFrame: letter/a4/slide, portrait/landscape) you drag and resize on the board (`FrameView`), `FrameBar` at the bottom, `Exporter.boardPDF`.
- **Video side window** (Editor/Video.swift; side window menu → Video…, or "Video" on a website): a WKWebView with an injected script that finds the biggest `<video>` (any frame), shows only it at its real shape ("Just the video" / "Whole page"), reports time. Transcript: page WebVTT tracks → YouTube caption tracks (json3) → on-device `SpeechTranscriber` (setting "Transcribe videos without captions"; downloads the file with the page's cookies; impossible for blob/MSE streams). Cached in Caches/captions. Frame grab: canvas drawImage, then a WebView snapshot; a one-colour result counts as blocked (DRM) and only the link is added. Moment links are text boxes with `link` (blue, underlined); a tap opens the video at that time (`?t=` for YouTube, `#t=` otherwise).
- Not verified on a device: frame grabbing on YouTube/Moodle (runtime check tells the user if it's blocked), YouTube caption fetch (YouTube can change it), on-device transcription.

## Round 8b (Dec 12 night, build 215 reports)
- Grid patches after a fast zoom were old-zoom tiles left on screen (a big bitmap shrunk without smoothing looks like darker grid). `PageTiles.settleSoon()` drops stale tiles 0.8 s after a zoom once nothing is drawing; stale tiles off the wanted rect go at once; a tile whose bitmap failed retries (up to 3).
- Magnifier: moves 0.45 s after the pen lifts (`magWork`), never mid-stroke; a new stroke cancels a pending move and stops a running scroll. Panel insets around `ui.barFrames`; hide (chevron / drag the handle down) leaves a "Magnifier" tab (`ed.magHidden`, mirror kept alive).
- Tape is a straight strip from start to end (`TapeDraw.straight`, live and at commit); lifted tape is a faint dashed outline; small shadow when covering. Laser: thin halo only.
- Hover preview cleared when the Pencil touches (the eraser "dot" left behind).
- Scribble to erase per brush (`t.scribbleTools`, switch in pen/highlighter/marker menus); marker and highlighter scribbles erase only their own kind.
- Marker grain and dry streaks toned down. Preset editor uses the brush panel's two-column layout. Quick ring dashed/dotted faces are whole, centred segments. Tab bar ends fade instead of clipping; + at the end makes a notebook (hold: New notebook…, New whiteboard).

## Round 9 (Dec 13): import/export everything, live tables, magnifier and video rework
- **Import any document** (`Services/Convert.swift`, `ImportAny.swift`): PDF, pictures, Word/PowerPoint/Excel (+ old formats, OpenDocument), Pages/Keynote/Numbers (WebKit if it can, else the preview inside the file), RTF, text, Markdown (`Markdown.html`), CSV, HTML. Office files are laid out by an off-screen WKWebView (`Web`) and printed to Letter pages; slides are found as same-size boxes and cut one PDF page each from one tall PDF. ZIP → a folder with its subfolders; several files → one notebook ("Import as one notebook"; pictures picked together always). Open-in from other apps for all of these (project.yml document types). `PDFMerge`/`insertPDF` add any file's pages to a notebook.
- **What comes along** (`ImportExtras.swift`): PDF ink/highlight/underline/shape annotations → editable strokes, sticky notes → comments, free text → text boxes, links → invisible `kind:"link"` objects (tap: side window web, or `page:N`), outline → bookmarks (CGPDF never drew annotations before). PowerPoint titles → bookmarks, speaker notes → comments (only when slides = pages). Word headings → bookmarks found with `findString`.
- **Files on a page** (`Editor/FileObjects.swift`): Add picture → From a file… → `FilePlaceSheet`: pictures (trimmed), live pictures (`src` bookmark + `srcPage` + `srcAt`; `refreshLive` when the notebook opens and "Update from file" in the selection menu), live table, or new pages.
- **Live tables** (`Model/Sheet.swift`): `kind:"sheet"` objects with `SheetData` (cells v/f/fmt/b, column widths). xlsx reader (shared strings, styles → simple number formats, bold, widths), CSV/TSV. `Formula`: + − × ÷ ^ %, comparisons, refs/ranges, SUM AVERAGE MIN MAX COUNT PRODUCT ROUND(UP/DOWN) ABS SQRT POWER MOD IF AND OR NOT MEDIAN STDEV LN LOG EXP trig; loops/÷0 → #ERR. Finger tap on a cell (not lasso) → `CellBar`; edits are undoable and recalc everything; rows/columns can be added. Max 300×40 cells.
- **Notability** (`NotabilityImport.swift`): Session.plist `$objects` dict with curvespoints/curvesnumpoints/curveswidth/curvescolors (alpha < 200 → highlighter); one embedded PDF becomes the pages under the ink; pictures go on pages at the end (positions unknown). Settings → Import from Notability takes files, zips or a whole folder. **Never tested on a real .note file.**
- **Web pages**: links that are web pages are saved as PDF (`Web.pdf(url:)`, default data store = side window sign-ins); side window browser has Save page as a notebook / Add page to this notebook.
- **Exports** (`ExportKit.swift`, `ExportDialog`): PDF (+ ink as PDF annotations, comments/bookmarks list pages, password), pictures (PNG/JPEG, one long, copy page), text (Markdown/plain, reading order: bookmarks, OCR paragraphs, typed text, PDF text, tables, comments), Word (headings/paragraphs/tables/comment quotes + page pictures), PowerPoint (a picture per page, page-shaped slides), flashcards (tab-separated, Anki/Quizlet). Pages: all/current/range ("3-7, 10, 12-")/bookmarked/choose. Minimal docx/pptx parts were validated with python-docx/python-pptx and LibreOffice.
- **Auto-export** (Settings → Library → Copy PDFs to a folder): bookmark in UserDefaults `sn.autoExportFolder`; a notebook is copied on close/background when newer than its copy; locked notebooks never. **Backup** (`Backup.make`, `.snbackup` = zip of the library incl. versions + settings.json, streamed, zip64) and **restore** into a new "Restored <date>" folder; sealed notebooks are re-added to `t.locked`.
- `ZipWriter` (stored/deflate, zip64), `ZipFile`, `XNode` (tiny XML DOM), `CRC32` in `Services/FileKit.swift`.
- Magnifier: header (drag handle, ← → along the line, ↵ next line, follow on/off `magAuto`, hide, close); stays left of the side window (`ui.peekWidth`); the toolbar button shows it again when hidden.
- Video: own controls (scrubber, ±10 s, play/pause, speed, add link/frame, whole page, mini player); "No video found yet" banner shows the page for signing in; mini player (`ui.mini` keeps the model alive) floats bottom-right and can be dragged.
- Not possible here: a real Share extension (needs an App Group and a second signed target; the share sheet's "Open in Superior Notes" works instead), Pages/Keynote/Numbers when WebKit can't read them (falls back to the file's preview picture), Notability picture positions and typed text.

## Round 9b (Dec 14): crash + lag on older iPads, eraser, moving pages
- TestFlight crash (Dec 8, build 149, iPad8,5 A12X, iPadOS 26.7.3): SwiftUI `CoreInteractionRepresentableEffect` asserting the main actor on a render thread = interactive glass. All `.glassEffect(.regular.interactive())` removed. `.github/workflows/feedback.yml` (run by hand) pulls TestFlight crash logs and feedback from App Store Connect (diagnosticSignatures 404 for this account).
- Lag on that iPad: **ink quality is never reduced** (the user's rule: writing is the product). Instead `LiveLayer.paint` draws only the part of the live stroke inside the repainted box (`LiveSlice.parts`: runs widened 14 points / 3 widths so the pixels match; pixel test) and skips committed/extra strokes whose bounds miss the box. `Power.slowChip` is only reported.
- Precision eraser: `Geo.cutCircle` cuts each segment exactly at the ring (radius r + w/2), keeps the stroke's other points. Eraser moves continue beside the page (`pageNear`), so off-page marker erases. `scribbleTools` default includes marker.
- Pages panel: "Move pages" mode: drag pages directly (no long press), the others reflow live; picked pages move together.

## Round 10 (Dec 16): scribble to erase, report button, side window list
- Reports (build 238): "scribble to erase never works", "side bar flickers", "side window recommended files update like shit".
- **Scribble to erase** re-tuned on 16 of his notebooks (Tools/scribble-check/README, tune2.py): 71% → 94% of scratch-outs over his
  real words erase; misfires on his writing ~15 → 2–5. Changes: `Geo.scribbleShape` (legs, loopy, selfCross; floor 10);
  `scribbleErase`: retrace of one stroke never erases (`Geo.isRetrace`), loopy needs ≥5 crossings and ≥50% on ink, 3–4 legs need
  ≥3 crossings (an M/W/Σ lying near ink isn't enough), only-trimming-a-line with ≤4 legs needs self-crossing, size rule 1.5× → 0.9×
  for 5+ legs, and ≥85% on ink with ≥5 steep (30°+) crossings skips the size rule.
- **Hold-to-snap was eating scribbles**: the hold timer only re-armed when the pen got 7 units from the anchor, so a tight scribble
  over a small word "held still", got snapped into a shape and skipped scribble erase (also the 4×4 ellipse from a dot-product dot).
  Now it re-arms after 20 units of travel too (`holdPath`), and 5+ legs never snap to a shape (unless extra shapes are on).
- Settings saved before the marker was a scribble default get it added once (`scribbleMarkerAdded`).
- Report button: `.sheet(item:)` with the capture (9 of 21 reports came with no screenshot or state from `.sheet(isPresented:)`).
- Side window menu: lists taken when it opens / the main notebook or tabs change (`offer`), not on every save (they were sorted by
  last change and jumped while writing); new section: the course folder's notebooks and PDFs. The flicker itself is not pinned down
  (no screenshot came with that report): ask for a new report from that screen.

## Round 10b (Dec 16 evening): toolbar flicker, palm, arrange drag
- "Toolbar flicker while writing" (not in screenshots: it's the compositor): the glass blinked clear, continuously while writing.
  Small glass flips between its light and dark look with what's under it. Two causes fixed: (1) a palm landing before the Pencil
  started a scroll that kept going (pan was only refused once the pen was already down) → inkBegan stops a running pan or glide
  (a majorRadius > 30 palm filter shipped in 242 and blocked finger scrolling: removed in 243 — never filter by contact size); (2) `GlassBG` now has a steady theme-coloured backing
  (55%) under the glass so what it samples doesn't change. If it still blinks, try a higher backing opacity first.
- Arrange mode: a picked-up bar scaled 1.02 *after* its offset, i.e. around the screen corner: it jumped ~25 pt off the finger
  and drifted while dragged. Scale now comes before the offset. Not done: a button can still lift out of a bar if the drag pauses
  (its `.onDrag`); turn that off while `dragID` is set if he reports it.

- Highlighter "rotates"/gaps when held still or wiggled (flat and round), and jagged in exports: no Pencil angle is used; the
  jitter points did it (flat end squared along the last tiny step, miter spikes, lumps). `Geo.cleanHL` drops points closer than
  0.3×width and keeps the end's direction; miter limit 2 on flat. Editable-PDF-ink export uses the cleaned points with round joins.

- App icon (Dec 16): the evergreen became a pencil (scalloped lead cut at the top, stump as an eraser): Tools/icon-pencil.svg.
  Christmas icon with ornaments (Tools/icon-christmas.svg) is an alternate (`ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`),
  switched by `SeasonIcon.apply()` on becoming active: Dec 1–25 Christmas, else the main icon. Tools/icon/README.

## Open / to watch
- Tab switching may still stutter because the notebook loads at the same moment; check if he reports it again.
- Not added: the increased-memory-limit entitlement (risk to TestFlight signing).
- Blur while drawing and tile seams: fixed twice already; confirm on device with build 186+.
- Build 149's eraser changes and everything in the Dec 8 build haven't been confirmed on device yet.

## Round 11 (Dec 16) — writing lag on older iPads
- Friend's iPad8,5 report (build 246 ink timing): move handling 0.1 ms, live draw 0.1 ms, but touches arrive ~14 ms late (worst 86). Our code is fast; the cost was LiveLayer re-sending its whole bitmap (`makeImage` → `layer.contents`) every frame.
- Fix: the pen stroke being written (solid, non-shape) and the highlighter are drawn by a `CAShapeLayer` (`LiveLayer.penShape`, `syncPen()`), using the exact same outline / stroked line, at full resolution. The bitmap is no longer repainted for them. Marker (grain texture), dashed pens and shapes still use the bitmap + LiveSlice.
- Test: `testLivePenVectorMatchesBitmap`.
- Next: friend updates and sends a report; "touch arrives late" should drop. If marker lags, do a GPU grain version.
- Build 250 report: still ~14 ms touch-late, our work ≤0.4 ms. Build 253: live stroke now uses ALL predicted touches (was `.first`), stroke syncs to the shape once per move; report adds screen fps, pencil samples per event, prediction distance. Waiting on the friend's 253 report plus a baseline report from Rehan's own iPad.
- Rehan's iPad15,5 (60 Hz) baseline: touch late 7.2 ms, 4.2 samples/event (normal). Friend's iPad8,5 (120 Hz): 16.9 ms, 3.5 samples/event = ~2 frames queued; Apple Notes instant there. Cause: `penShape` frame was the whole page, so every path change redrew the full screen + glass at 120 Hz. Fix: `place(_:pad:)` sizes the layer to the stroke's bounds. Report adds "main thread busy per turn".
- Build 256 report: main thread 5 ms/turn while writing (ours 0.4), 3.0 samples/event, 15 ms late. Fixes: (1) pen-down set `c.fly = nil` unconditionally → EditorController objectWillChange → whole SwiftUI chrome rebuilt every stroke; now guarded. (2) `CanvasView.lowLink`: UIUpdateLink with wantsLowLatencyEventDispatch + wantsImmediatePresentation + requiresContinuousUpdates, enabled only while the Pencil is down (InkGesture). Apple's documented path for non-PencilKit pencil apps. Report shows "low-latency Pencil x% of frames", CA commit share, UI rebuilds while writing, >1 s hangs.
- Build 260 crash (TestFlight log): `-[UIUpdateLink setRequiresContinuousUpdates:]` trap on pen-down. Probe workflow (`.github/workflows/probe.yml`, `LogicTests/LinkProbe.swift`, gated by LINK_PROBE) proved: setting requiresContinuousUpdates while the link is disabled traps; after enabling it's fine; the app's link (low-latency dispatch + immediate presentation, no continuous updates) runs fine in a scene window. The earlier test "hang" used a scene-less UIWindow. Build 270 shipped with the link off; next build turns it on (`CanvasView.lowLatencyOn`, created in didMoveToWindow). feedback.yml now keeps 200k chars of crash logs.

## Round 12 (Dec 17): reports on build 273 (Rehan's iPad) + friend's requests
- "Stroke blurry then sharp when finished": LiveLayer frames were snapped to whole *points*; at zoom 1.38 (2.77 px/pt) the bitmap sat between screen pixels and was resampled until the tiles (pixel-aligned) took over. `LiveLayer.pixelSnap` snaps to whole pixels (96-pt grid in pixels); the vector pen shape's frame too. Test `testLiveLayerSitsOnWholePixels`. Likely also the older "blurry while drawing" reports.
- "Toolbar / tab bar half black": not a drawing gap. The dark strip is the page margin; glass bars straddling the page edge took a light look over the page and dark over the margin. Friend: glass turned light over a white page in dark mode (iPadOS 26). `GlassBG` backing raised 0.55 → 0.88 and the colour scheme forced to the theme; round glass buttons (`appButton(circle:)`) get the same backing.
- All glass goes through `.surface(in:)` / `.glass()` / `.appButton()` / `UIGlass.style` now. New setting **Simple look** (`t.simpleUI`, env `\.simpleUI`, `Power.simpleUI` for UIKit): solid fills, bordered buttons, no glass.
- New setting **Diagnostics** (`t.diagnostics`, `Diag.off`): InkStats, Counters and Energy record nothing when off; report says "ink timing: off".
- Tab groups: an × on every group closes all its tabs (`TabActions.closeGroup`, with Undo toast; also clears the side window); a tab dropped anywhere on a group goes in (whole cluster is a drop target, outlined while over); group panel has "Close all".
- Report data (273, M2 60 Hz): low-latency Pencil 0% confirmed — iPadOS didn't grant it on that iPad; unknown on the friend's 120 Hz iPad. UI rebuilds while writing ≈1.8/stroke are DocPulse (rev + undoN), cheap views only.

## Round 13 (Dec 17): writing lag on the 2018 iPad Pro — 4-agent audit, fix
Friend's build-273 report: touches 21 ms late, 4.4 samples/event (~55/s), 96/120 fps, main thread 6.8 ms/turn, our handler 0.2 ms, low-latency 0%.
Causes found (agents: per-frame audit, SwiftUI audit, 256→273 diff, how fast-ink apps do it):
1. **Pencil pressure corrections repainted the live bitmap for vector strokes** (`estimatedUpdate` → `setNeedsDisplay(rect)` → full `render()` + `makeImage` upload, ~once per event, untimed). Now vector strokes only reshape their shapes.
2. **Bitmap unparked at every pen-down and fully repainted at pen-up and at tile hand-off** for pen strokes. `LiveLayer.isEmpty` ignores a vector stroke; finished pen/highlighter strokes are **held as shapes** (`hold`/`letGo`, released with `committed`) instead of drawn into the bitmap.
3. **Long strokes rebuilt a huge path every frame** (render server re-rasterised thousands of quads). The settled part is frozen into parts (`freezeLag` 48, `freezeChunk` 64, `freezeOverlap` 4); only the tail is rebuilt. `StrokeDraw.outline(_:range:)` / `trace(_:_:range:)` give exactly a stretch of the whole stroke's outline (computed with the whole stroke around it), so parts together = the tiles' pixels. Pen only (highlighter's cleaned points don't map 1:1). Groups are fitted to their shapes (`fit`) so see-through strokes' group opacity stays small. A zoom remakes frozen/held shapes (`contentScaleFactor` didSet).
4. **`clearSel()` set `cropping = nil` unconditionally** → EditorController objectWillChange on every pen-down → whole chrome + `updateUIView`. Guarded.
5. **UIUpdateLink off** (`lowLatencyOn = false`): never granted; 273 was worse than 256 on the same iPad with it on.
6. 120 Hz request while the Pencil is down (`CanvasView.writing`, `RateTick`), independent of Diagnostics.
7. Simple look on by default on pre-A14 iPads (`ToolState.olderIPad`, one-time `simpleUIChecked` migration since 277 may have saved it off): glass over changing ink costs offscreen passes every frame.
Tests: `testLivePenShapesMatchTheTiles` (400-pt stroke written point by point; ≥4 frozen parts; pixels vs `StrokeDraw.draw` < 0.3% differ, while writing and held), `testLivePenVectorKinds`.
- Build 279 shipped with round 13. testCommitIsCheap measured 4.7 ms once on CI (limit 3; commit path untouched) — re-run to confirm it's runner noise.

## Round 14 (Dec 18): scrolling speed, booklet pages, snap pull-away, ratio lock, advanced settings
From 5 read-only audits (scroll/zoom, tile/PDF pipeline, app hot paths, booklet plan, ratio bug):
- Tiles: stale jobs cancelled when a tile goes (`Tile.op`), on-screen tiles `.veryHigh` vs margin `.low`, finished tiles applied in one CATransaction per main turn (`PageTiles.finish`), 2 workers while moving (`PageTiles.moving`), per-version `InkIndex` grid (64-unit cells) so tiles don't filter/scan every stroke, objects culled per tile. Test `testTileInkIndexDrawsTheSame` (byte-identical).
- `moving`/`viewTick` moved to `ViewPulse` (`ed.vp`, `OnView`): scroll start/end no longer rebuilds the whole editor chrome. Comment pins don't publish while moving (cards step aside, re-placed at settle). `applyTouchMode` only assigns changed values. `relieveMemory()` throttled to once per 30 s (force on memory warning). Notebook decode uses `c.opt` (decodeIfPresent) instead of throwing `try? decode` per missing key.
- Booklet pages: `Page.bk` + `bs = 2`, `h = base/2` (800 wide = two 400-wide halves), `Notebook.pageBk`/`newPage()`. Sizes "Letter/A4/A5 booklet" in the new-notebook picker. Paper drawn per half (`PageRenderer.drawBooklet`, faint fold on screen). Page menu: "Split into 2 pages" / "Make booklet with next" (`splitBooklet`/`joinBooklet`, static pure versions; index/comments remapped; one Undo). PDF export 1224-wide booklet pages, option "Split booklet pages" (`ExportOptions.splitBk`; bookmarks skipped then). Max zoom ×2 for booklet notebooks. AI page header explains halves.
- Shape ratio lock applied on new shapes and conversions (`Shapes.square`).
- Snapping: `Shapes.magnet` (Snap strength), pull-away release while dragging (`snapDrag`, `snapRelease`, `snapRest`).
- Settings: Advanced toggle (`t.advanced`); new: snap strength/rest, draw ahead of Pencil, 120 Hz while writing, sharpen while pinching, draw pages ahead, drawing threads, zoom-out limit, scrolling glide, copy interval. Footers shortened.

## Round 15 (Dec 18): whiteboard, menus, fits, collaboration
Design decisions: DESIGN-menus.md (mockups: https://claude.ai/artifact/JjFodM1qSzL6XMkKXndYPX).
- Whiteboard: new boards start 8×6 screens (bs 8), grow 1.5 screens before an edge in 3-screen steps, shifts in whole dot spacings, redraw covered by a snapshot. No New page button. Dots 1.4 px, every 4th when crowded, fade out. Boards = the notebook's pages, one shown at a time (others parked far off-screen); tabs where the page counter is (BoardTabs). Ink point spacing now measured on screen (minStep2/holdU in inkMoved). Saved points keep 0.01/bs precision. Shape snapping grid is /unit (EditorController.pgrid).
- Graph card on the graph (AxisPanel), curve card docked under it (CurvePanel, DockPlace, roomBelowGraph adds bottom room). Tap a line or axes → openGraph. Labels: Plots.place la = [x, y, edge]. Arrows 5.5/3.2, ticks ±2.5. Labels on by default.
- Fits: Ink/Fits.swift (least squares, sine sweep, best by adjusted R²). Points = stroke kind "pts" (geo.data in graph units), fit curve = plot with geo.fit/src; Plots.refit runs in applyShape and syncPlots. Pencil tap adds a point (fitDot in inkEnded).
- Shape bar: copy/cut/paste/duplicate/style (+fill), ••• menu. Copied picture card (ed.copied, CopiedCard).
- Board tools (Editor/BoardTools.swift): stickies (PageObject.fill/pad), templates, icons, connectors (geo.from/to, fixed in push), align/distribute/group(grp)/lock(lk), SVG in/out (Services/SVG.swift), present frames, dates to Calendar (write-only access).
- Collaboration: cloud/src/room.ts (Room DO: encrypted ops log, presence/live relay, snapshots, blobs, landing page /j/<room>~<token>#<key>). App: Services/Collab.swift (Me, Seal, ShareStore, CollabClient), Services/CollabShare.swift (share/join/folders), Editor/CollabEditor.swift (deltas out/in, own undo via UndoOp.delta, layers via viewPage, presence, tasks, votes), UI/CollabUI.swift (TopBar/CollabBar, panels, share/join sheets). Shared boards don't grow (roomyForSharing makes them 24 wide first). superiornotes:// scheme handles joins.

## Round 16 (Dec 18): performance recording
Report → "Record 1 minute of use" (App/LiveProfile.swift). Records 60 s and sends it as a report with the full text in `profile`
(worker: GET /reports/<key>/<id>/profile). Contents: frames + missed frames by context (writing/scrolling/zooming/menu/library),
run-loop turns > 4 ms (with Core Animation commit part), main thread stack samples ~200/s while busy (thread_suspend + frame
pointer walk, nothing allocates while stopped), other threads ~50/s when they run, per-thread CPU, Energy sections, Pencil
timing, SwiftUI change counts, memory/heat, timeline. Names: system code via dladdr on the iPad; app code comes out as app@<unslid function start> (LC_FUNCTION_STARTS) —
name it with `python3 Tools/symbolize.py rec.txt <dsym dir>` using CI artifact dsym-<build> (keeping names in the app doubled its size). Unsent recordings retry on foreground.

## Round 17 (Dec 19): lag fix from the recording, gestures, snapping, settings
- Recording (2018 iPad Pro): Convert.types was a computed var making UTTypes (IPC to launchservices) every time Rail/DocHost bodies ran — ~55% of main thread, 100–370 ms stalls. Now static let (also GoodNotesImport.types, Convert.backupTypes). Never compute UTTypes in a view body.
- Tiles keep their PDF picture (Tile.paper, keyed by pdf page + tile pixels) and reuse it on redraw.
- Gestures: a second finger ends a finger drag (InkGesture) and ink may recognize alongside the multi-finger taps/holds. Selection shortcuts (g.selShort, default on): two-finger hold duplicates, three-finger hold copies. More gesture actions (marker, tape, laser, magnifier, bookmark, full screen, dark/light, paste, selection actions).
- Snapping: t.selSnap / t.selSnapStrength — moved selections pull their nearer edge onto grid lines (EditorController.selSnapped), with snapRelease.
- Settings regrouped: Look · Pages & Zoom · Pencil & Writing · Select & Snap · Shapes & Graphs · Highlighter · Gestures · Library, Saving & Files · Performance · AI · Stats; search box (SettingsIndex.swift, generated: run `python3 Tools/settings_index.py` after changing settings); "Show every option" at the bottom of the sidebar.
- Popovers follow the app's dark/light (PopSurface). Simple look uses one colour everywhere (UIK.solid). Glass on iPadOS 26 vs 27 still to compare: screens job now shoots the oldest iPadOS 26 runtime too.

## Round 18 (Dec 22–31): review, fixes, features, cleanup
- Two reviews (Dec 22, and a second independent one Dec 31). Fixed: failed saves counted as saved; export links carried the connector key;
  undo memory; 1,072-byte strokes (now 384, `Boxed`); tab switches decoding on the main thread; search decoding every notebook; pages
  redrawn when one is added; sharing (removal, comments overwritten, 900 KB drops, catching up, a crash losing others' ink).
- New: units calculator, links between notes, ruler, recordings tied to ink, nightly backup, storage page, widget, Shortcuts, iPad search,
  keyboard shortcuts, Pencil Pro roll for the chisel marker.
- Second review: offline ink lost when a newer full copy came in (`putBackPending`); a failed full-copy download counted as done; two people
  adding a page at once deleted one (`Structure.cut`, `merged`); a 403 from anywhere ended a share (`checkEnded`); copies of a shared notebook
  joined it; recordings deleted when they couldn't be opened; units (Hz/rpm by 2π, `mm2`, `5 ft 3 in`, `1 1/2 in`); links by page, not name;
  backups inside backups; big notebooks read twice; PDF copies without searchable handwriting.
- From r/GoodNotes complaints: back arrow on the notebook you were in, open where you left off (`t.resume`, skipped once if the last reopening
  didn't last 6 s), first/last page (hold the page counter, gestures, keyboard), a line of its own ink under pen, highlighter and marker,
  lists carry on for dashes and numbers.
- Cleanup: about 1,700 lines of unused code and files; two switches in Settings that did nothing ("Open the graph panel", removed on purpose in
  Dec when he didn't want panels opening by themselves; "Name new notebooks as I write", covered by "Name untitled notebooks").
- Logic tests 27 → 13 min: the simulator was started before the build and took the Mac's cores. Of 80 failed runs: 28 never got to the tests
  (simulator setup, Dec 1–4), 19 a test, 18 types, 6 syntax.
- The second review's check of those fixes found ten more, all fixed: undoing a page step in a shared notebook put the whole old pages back over
  everyone's newer ink (live since sharing shipped, Dec 18; now `undoSharedPages`); ink and pictures changed by a page step never reached others; `F1 = 5 kN`
  read as a farad; a trashed, recreated and restored name could unshare the real notebook; page order could differ after moves at the same time;
  comments sent by page number landed one off (`pid`); `[ship]` in a message could be cancelled half-way (uploads are by hand, on main, now).

## Round of Jan 1 2027
- Arrange rewritten: drag straight away, overlaps can't happen (`BarPlan`), undo, a − on every button, corner resize. Hold any toolbar to start.
  Presets take the same number of cells for every tool, so switching pens never moves the other buttons.
- ••• is one panel with two tabs (Notebook, Page) and only shows tools that aren't on a toolbar. Hold the page number: the same page actions and a slider.
  Hold the battery: how long it lasts, brightness, lighter mode, what the corner shows.
- Recordings: pause, marks, waveform, list, page follows, words on the iPad (`Spoken`, one at a time, only while charging unless asked).
- Portrait, with its own toolbars if wanted. Checked on iPad mini screenshots both ways (`[mini]`).
- New notebook: starts as class notes, homework, lab report, logbook, week plan, to do, whiteboard or any notebook kept as a template; covers; names that carry on
  ("HW 4"). New group: starts with a set of notebooks, its website, any colour. The keyboard no longer opens by itself there: it hid the choices.
- Importers rewritten and added: Notability (.note and the newer .ntb), OneNote .one, Noteful, Samsung Notes, CollaNote, Flexcil, Nebo, reMarkable, Xournal++,
  Excalidraw, tldraw, Rnote, InkML, Saber, PencilKit. Tested off the Mac on about 180 public sample files and on thousands of damaged ones. Not read: .onepkg
  (needs LZX), BOOX, Noteastic, Stylus Labs Write, pictures in Nebo, vector pictures in Rnote, equations in OneNote. White ink on dark paper turns black.

## Second round of Jan 1 2027
- Add-ons rebuilt. Before, any script could call every tool in the app (delete, settings, other notebooks), was installed by an AI without a look, and could
  freeze the app. Now: a script gets a copy of what it's allowed and hands back a drawing, checked and put on the page as one Undo step
  (`AddonRun`, `AddonDrawing`); anyone's but the app's own runs in a worker in a process of its own with no network and a time limit (`AddonBox`);
  nothing from outside is added before the review screen. Forms with a live picture, parts shown under the pen while placing, a new panel and list.
- The first Circuits is kept word for word as Circuits Legacy (off; turning it on turns the new one off). The new one uses its resistor and inductor
  recognition unchanged (400 drawn parts compared), and adds wires that join, values, whole circuits. Toolbar, sliders and ring buttons move over.
- New: Statics, Beams and stress, Differential equations, Thermo and fluids, Control systems, Tables and plots, Formulas and units, Logic gates, Page kit
  (took over Date stamp and Box the title). Their answers are checked in `Tools/addons_answers.mjs`.
- Presets from how you write (`Habits`): after an import, or Settings → Library. At most four per tool, needs enough strokes, never changes anything by itself.
- Graph panel at the side (`GraphPanel`, `GraphEditing`): equations, points, axes, and variables and functions for the whole notebook (`Notebook.defs`). Pulled out by a tab at the edge, or by tapping a graph on a wide screen. One thing at the side at a time: AI, index, graph panel, side window.
- A curve keeps what its names stand for (`ShapeGeo.defs`), so it draws the same when it's copied, shared or exported. A slider drag is one Undo step for every page it changes.
- New graphs pick their own tick steps (`geo.auto`, `Shapes.autoSteps`) from their size and from what's on them; worked out in `push`, never while writing. A step picked by hand stays. Older graphs keep theirs.
- `#rrggbbaa` colours were read wrong everywhere (see-through fills came out solid in another colour).
- Bug sweep by area, about 100 fixed. The ones that matter most when reading old code:
  - New pages: one place decides what a page looks like (`Notebook.newPage(at:like:)`): like the page beside it. Twelve places each had their own idea.
  - Highlighter categories: a category was only a colour, and the default ones used colours that weren't in the swatches, so nothing was filed. Highlights
    now carry their category (`Stroke.ix`), entries their highlight (`IndexEntry.sid`), and the index follows the page (`HighlightIndex.swift`).
  - Undo: an edit left half done (equation, drag) kept an old copy of the page and could wipe later writing (`closeEdits`, `finishShape`).
  - Graphs: a graph is one thing (its curves, points and shading go with its axes); ranges always take; `sin(x)²`, |x|, sec… are read; numbers sized for
    booklets and whiteboards (`ShapeGeo.u`).
  - Files: names starting with a dot, endings like "Lab 1.2", a full iPad, restoring into a damaged notebook, backups that skipped names ending in a dot.
  - With AI off, "Name with AI" still sent the page out. Blocked where requests are made now, not at each button.
