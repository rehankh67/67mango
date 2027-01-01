# Superior Notes: handoff

Read this first: what the project is, how Rehan wants it worked on, and the rules that keep notes safe. Why things are the
way they are, round by round, is in HISTORY.md (search it, don't read it through). Menus and collaboration designs: DESIGN-menus.md.

## The app
Native SwiftUI + UIKit notes app for iPad (GoodNotes replacement), iPadOS 26+, portrait and landscape, one window. Project made by
XcodeGen (`project.yml`), CocoaPods for Google ML Kit handwriting, a Cloudflare Worker in `cloud/`. The repo is **public**.
- `Model/` notebooks, files, library, settings, encryption. `Ink/` drawing and geometry, no UI. `Editor/` the canvas
  (`CanvasView`: PageTiles + LiveLayer per page), `EditorController`, `DocHost` (chrome), `BarGrid` (toolbars), sharing.
- Toolbars: `Model/BarPlan` (arithmetic only), `Editor/BarGrid` (drawing and dragging), `Editor/Arrange`. Portrait can have its own set (`tall:` keys).
- Importing: everything goes through `ImportAny.run`/`item`. Other apps' notes: `Services/Foreign` (plain Foundation readers → `FNote` → `ForeignImport.build`);
  a file's kind is told by its insides (`ForeignKind.of`). Credits in THIRD-PARTY.md.
- New notebooks: `Model/Starter` (layouts, covers, names), `UI/Create` (the sheets). A cover is a page whose paper is `cover:style:#colour`.
- Add-ons: `Services/Addons` (list, placing, the AI's tools), `AddonRun` (how one runs and what's checked), `AddonMaker` (what an AI is told, trying one
  out), `UI/AddonPanel`, `UI/AddonStore`. The app's own are `Addons/addon-*.js` with their description in the first comment; what a script can use is in
  `addon-prelude.js`. After changing one: `node Tools/addons_test.mjs --shots DIR` draws everything. Keep `AddonRun.letters` and `textInk` in that file the
  same. Never give a script a way to reach the app: it only returns a drawing.
- Highlighter categories and the index: `Model/HighlightIndex`. New pages: always `Notebook.newPage(at:)`.
- `Library/`, `UI/` (theme, settings, modals, tabs). `Services/` import/export, search, handwriting, AI, connector, backup.
- `App/` start-up, shortcuts, and the test modes (`-SNSnap …`). `Widget/` the Home Screen widget.
- `cloud/` `index.ts` the Claude connector (`/mcp/<key>`, `/up`, `/f/<token>` downloads, `/report`), `room.ts` shared notebooks.

## How Rehan works
- He installs from **TestFlight**. "Just build it" = push, confirm it builds and uploads, report briefly.
- Short replies, plain words; list what will change before big changes. He can't hand-test everything: catch logic bugs here.
- UI text short and plain, no helper text. No lag and no battery cost for a feature. Ink quality is never reduced.
- Never use credentials pasted in chat, never commit a key. Secrets are GitHub secrets, entered by him. His notes, ink and
  reports don't go in the repo.

## Working on it
1. Branch `fixes-<something>`. There's no Mac here: **`Tools/check.sh` before every push** (syntax, glass rules, settings search,
   secrets; `SWIFTC=` any Swift 6 toolchain, Linux is fine). Pure code (`Units`, `Geometry`, `Fits`…) can be run on Linux: do.
2. Push. The branch builds (~7 min) and runs the logic tests (~12 min). Put changes in one push: a second push cancels the first
   (a quarter of all Mac time went to cancelled runs). Changes to `*.md` alone start nothing.
3. Before pushing, look for what the compiler here can't see, the usual causes of a failed build: a computed property starting with
   `set.` (write `self.set.`), tuples without labels used as `.x`, main-actor calls from `Task.detached` or `nonisolated`, a `switch`
   missing a new case, `x.a?.b = x.a?.b?.map…` (reads and changes `x.a` at once), long expressions in a view body.
4. Merge to `main`. That also **deploys the worker** if `cloud/**` changed, before anyone has the new app: the server must keep
   working with the app version people have. `cloud/test.mjs` runs first.
5. Ship only when he wants it: every upload emails all testers. By hand, on main only:
   `gh workflow run build.yml --ref main -f ship=true`. It runs the logic tests first and doesn't upload if one fails (a speed budget can fail
   on a busy Mac: look, then `gh run rerun <id> --failed`).
- Other jobs by tag in the newest commit's message: `[mem]` memory and CPU profile (after any change to drawing or caching), `[m1]` heavy
  use, `[robot]` UI robot, `[screens]` every screen in dark and light, `[mini]` every screen on an iPad mini, upright and sideways. `feedback.yml` by hand: TestFlight crash logs.
- Version stays **1.1** (1.0.134 would sort above 1.0); the build number is the run number.
- The upload archives unsigned and signs on export (archiving signed made a certificate per run until Apple's limit).
- After changing Settings: `python3 Tools/settings_index.py`. New settings also go in `SettingsDocs.about` (Tools2.swift).
- Simulator builds leave ML Kit out (`#if canImport(MLKitDigitalInkRecognition)`).

## Rules that protect notes
- **One writer**: only `NotebookFile.queue` writes notebook files. A closed notebook is changed with `NotebookFile.update`; an open one
  through its editor. Before a package moves, `Library.release` (flush, wait for the queue); after, `Library.followed`.
- Saves write a new file and swap. A failed save is held (`unsaved`) and retried; nothing is marked saved until it is. An unreadable
  notebook is never saved over. Versions every 15 min.
- New fields in saved types are optional and old files must still load (`Models.swift` decodes item by item). Never remove a field that
  old files need. `PackedPoints.write` is off: this build reads packed ink, turn writing on only once every tester has it.
- Locked = encrypted (`Vault`). Anything that reads or writes package files goes through `Vault` or `NotebookFile`; a locked notebook
  leaves no plain text anywhere (search text, thumbnails, PDF copy, Spotlight, memory).
- Never throw away something that couldn't be read (a recording, a save, a share's key): keep it and try again.
- Shared notebooks: changes are merged by id, never whole lists (`ListDelta`, `Structure.merged`). Anything unsent is put back after
  catching up. `lastSeq` moves only after the notebook is saved.

## Rules for speed
- Nothing that rebuilds the editor's chrome while writing: don't assign an `@Published` in `EditorController` at pen-down unless it changes;
  page state goes through `DocPulse`/`ViewPulse`. Never create an `EditorController` outside `DocHost`'s `StateObject`.
- Tiles draw off the main thread from lock-protected copies, never from the view. The pen's live stroke is vector shapes
  (`LiveLayer.penShape`); finished ink is added over the tile's bitmap.
- No `UTType` in a view body (it asks the system each time: 100 ms stalls). No decoding a notebook on the main thread (`DocGate`).
- Not worth trying again: UIUpdateLink low latency (never granted, slower where it was on), CATiledLayer (blanks tiles), dropping touches
  by contact size (blocked finger scrolling), interactive glass (crashed on iPadOS 26.7).

## Design rules (strict: the same everywhere; `Tools/ci/glasslint.py` checks)
- Apple's plain Liquid Glass through `.surface(in:)`, `.glass()`, `.glassRect(UIK.panel or UIK.bar)`, `.appButton()`, `UIGlass.make()`.
  No tint, no blur materials, no shadow on glass, **never glass inside glass**: in there use plain or `.bordered` buttons and `.fieldBG()`.
- Text on glass: `Color.primary` / `.secondary` / `.accentColor`. Radii: `UIK.panel` 24, `UIK.bar` 25, `UIK.field` 12. Active tool = capsule.
- Toolbar buttons are `RailButton`. Panels open where the thing was tapped; numbers are sliders, not keyboards; toggles are switches.
- Simple look (`t.simpleUI`) replaces glass with solid fills, on by default on iPads before A14.

## Problem reports
The ladybug button sends text, a screenshot and app state to the worker: `GET /reports/<key>`, `/reports/<key>/<id>/shot`, `/profile`;
`DELETE /reports/<key>/<id>` when handled. The key is his connector's. Name the app's functions in a recording with `Tools/symbolize.py`
and the `dsym-<build>` artifact.

## Not checked on a real iPad yet
Recording sound (and a call in the middle), the widget and its signing on upload, nightly backup, ruler with fingers and Pencil, Pencil Pro
roll, two iPads editing the same pages offline, opening where you left off, video transcripts, dragging in Arrange, turning the iPad while writing, recordings written down as words, drawing with a finger
then scrolling with two, tapping points onto a graph with the Pencil, holding a circuit part with an add-on that isn't the app's own.

## Known, not done
- Your own iPads don't sync by themselves (share the notebook with yourself meanwhile). Needs a design of its own.
- PDF pages added to a notebook after it was shared: the others get the pages but not the PDF under them (`source.pdf` only goes up when sharing).
- No Share extension (needs an App Group); "Open in Superior Notes" works.
- Split view code (`lib.split`, `SplitPane`) is only reached by the screenshot test; the side window replaced it.
- His signature was removed from `Tools/hwr-eval` but is still in the git history.
