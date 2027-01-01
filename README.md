# Superior Notes

**A handwriting notes app for iPad and Apple Pencil, built for engineering coursework.**

Write on grid, engineering, lined or blank paper, mark up PDFs, and find anything you've written later. Everything is saved as real files you can see in the Files app.

---

## Features

| | |
|---|---|
| **Ink** | Sharp, low-latency pen and highlighter with presets you can save, rename and reorder |
| **Paper & PDFs** | Engineering, grid, lined and blank paper; import PDFs, insert PDF pages, export or print |
| **Pages** | Index with thumbnails: rearrange, duplicate, delete, drag pages between notebooks |
| **Library** | Folders that are real folders in Files, plus groups that open together as tabs |
| **Search** | Handwriting recognition on the device, so written notes are searchable |
| **Workspace** | Tabs, a side window for a second notebook, comments in the margin, bookmarks |
| **Tools** | Calculator and graph panel with a built-in math keypad, shapes, text, images |
| **Your layout** | Toolbars you arrange, resize, add and remove; a Pencil ring you edit by dragging |
| **Add-ons** | Small installable tools that add their own buttons and toolbars |
| **Claude** | Ask Claude about a page, or connect Claude to the app to read and write your notebooks |
| **Safe saving** | Saves in the background and keeps a backup, so a crash or a bad file never costs you work |

## Install

The app is shared through **TestFlight**. Open the TestFlight invite on your iPad, install Superior Notes, and new builds arrive as updates.

Found a bug? Tap the **ladybug** button (library header or tab bar), describe what happened, and send. A screenshot and app details go along with it.

## How it's built

- **Swift + SwiftUI** with UIKit for the page canvas, iPadOS 26, Liquid Glass throughout
- **XcodeGen** generates the Xcode project from `project.yml`
- **GitHub Actions**: every push builds the app; uploads to TestFlight are started on purpose, after the tests pass
- **Cloudflare Worker** (`cloud/`): the Claude connector, file uploads, and problem reports

```
SuperiorNotes/
  App/        app entry, window, crash reports
  Editor/     canvas, toolbars, index, side window, page tools
  Ink/        stroke drawing
  Library/    folders, groups, file browser
  Model/      notebooks, settings, saving
  Services/   search, PDF text, Claude, connector tools
  UI/         shared views, settings, dialogs
cloud/        Cloudflare Worker for the connector
Tools/ci/     build checks (glass style lint)
```

## Developing

See [HANDOFF.md](HANDOFF.md) for the build flow and the rules the code keeps to, and [HISTORY.md](HISTORY.md) for what changed and why.
