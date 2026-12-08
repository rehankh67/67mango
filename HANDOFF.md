# Superior Notes: handoff for a new chat

Read this first. It sums up where the project stands and how Rehan wants it worked on.

## The app
- Native SwiftUI iPad notes app (GoodNotes replacement). Code in `SuperiorNotes/`, project made by XcodeGen (`project.yml`), CocoaPods for Google ML Kit handwriting.
- iPadOS 26+, Liquid Glass UI. Main pieces: `Editor/` (CanvasView = UIKit page canvas with PageTiles + LiveLayer per page, EditorController, DocHost = editor chrome, BarGrid = toolbars on a grid), `Library/`, `UI/` (Theme, Settings, Modals, TabBar), `Services/` (GoodNotesImport, Exporter, Handwriting, Brain/AI, Remote connector, Awake/Power/Memory), `Model/`.
- Cloudflare Worker connector in `cloud/` (MCP at `/mcp/<key>`, uploads at `/up/<key>`, downloads at `/dl/<key>/<id>`).

## How Rehan works
- He installs from **TestFlight**. Push to `main` → GitHub Actions builds and uploads automatically. "Just build it" means push, confirm it compiles and uploads, then report briefly.
- Keep replies short; list what will change before big changes.
- Never use credentials pasted in chat. Secrets live in GitHub secrets (ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8, APPLE_TEAM_ID, CLOUDFLARE_API_TOKEN), entered by him.

## Build and release (.github/workflows/build.yml)
- Jobs: `build` (glass check + unsigned IPA release `build-N`), `testflight` (archive **unsigned**, signed on export with the API key; archiving signed used to create a certificate per run until Apple's limit).
- Version is fixed at **1.1**; only the build number (run number) goes up. Don't go back below 1.1 (old builds were 1.0.134, which would sort above).
- A new push cancels the previous run.
- Test jobs run only on request, via tags in the commit message: `[m1]` memory test, `[robot]` UI robot, `[tests]` logic tests (optimized build), `[screens]` screenshots of every screen in dark and light.
- Simulator test builds drop ML Kit (no Apple-silicon simulator build; `#if canImport(MLKitDigitalInkRecognition)` guards). `Tools/ci/pickdev.py` picks simulators; the build Mac can't run the M1 iPad Air, so tests use same-screen iPads.
- `Tools/ci/glasslint.py` fails the build if any screen uses plain system glass, a blur material, a one-off corner size, a shadow on glass, or a popover without `.popGlass()`.

## Design rules (strict: UI parity everywhere)
- One glass: `Glass.sn()` / `.glassRect(UIK.panel or UIK.bar)` / `.glass(Capsule())` / `UIGlass.make()` for UIKit, all tinted with `UIK.tint`. Popovers get `.popGlass()`. Fields/chips/bubbles use `.fieldBG()`.
- Radii: panels `UIK.panel` (24), bars `UIK.bar` (25), fields `UIK.field` (12). Active-tool highlight is a Capsule.
- No shadows on glass (paper things like covers, page previews, pins may keep them).

## Memory/performance (Rehan's friend crashed on an M1 iPad)
- Select-all drags move a picture (`slideSnapshot`); PDF copies/exports stream page by page (`Exporter.pdfFile`); GoodNotes import streams to disk; undo trimmed by steps and by ink it uniquely holds; caches purge on memory warnings; Lighter mode (off/auto/on).
- `App/MemTest.swift` (`-SNSnap memtest`): 600-page GoodNotes import, scroll, 4000-stroke Select All/drag, zoom, index, background PDF copy. Last result: peak ~470–550 MB of a 1200 MB budget on all test iPads.

## Recent changes (build 149, version 1.1)
- Eraser: tapping it while selected opens size/mode; hold no longer swallows the next tap; "go back to pen" is a setting.
- Lassoing part of a PDF with no ink is a picture (copy/share/add); PDF text copy is in its ⋯ menu; "Copy picture of this area" for ink selections.
- Stronger single glass tint, also inside popovers; capsule tool highlight; sliding tab highlight; "Move pages freely" (half a screen of room each side, setting on by default).
- Gestures: two/three-finger double tap and hold with many actions; Use AI master switch; Settings reworded with descriptions; Performance & Battery page.

## Open / to watch
- Tab switching may still stutter because the notebook loads at the same moment; check if he reports it again.
- Not added: the increased-memory-limit entitlement (risk to TestFlight signing).
- Build 149's glass and eraser changes haven't been confirmed by him on device yet.
