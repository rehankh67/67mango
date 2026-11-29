# Superior Notes

Native iPad notes app: PencilKit ink on engineering/grid/lined paper, PDF annotation, folders that are real folders in the Files app, handwriting search (Apple Vision, on device), comments, print/PDF export, and a Claude tutor that circles mistakes on the page.

## Build
Every push to `main` builds on GitHub's macOS runners (`.github/workflows/build.yml`):
XcodeGen → unsigned `xcodebuild` → `SuperiorNotes.ipa` attached to a GitHub release, plus `source.json` for SideStore.

## Install with SideStore
1. Install SideStore once (needs a computer one time for the pairing file).
2. In SideStore › Sources, add
   `https://github.com/rehankh67/67mango/releases/latest/download/source.json`
3. Install Superior Notes from that source. New builds show up as updates.

## Claude
Settings › Claude › paste an Anthropic API key (stored in the Keychain).
