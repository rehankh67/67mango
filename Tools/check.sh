#!/bin/bash
# Everything that can be checked without a Mac, in seconds. Run before every push (CI runs it first too).
#   Tools/check.sh          SWIFTC=/path/to/swiftc if it isn't on the PATH (any Swift 6 toolchain, Linux is fine)
cd "$(dirname "$0")/.." || exit 1
bad=0
say() { echo "$1"; bad=1; }

SWIFTC=${SWIFTC:-$(command -v swiftc)}
if [ -n "$SWIFTC" ]; then
  # syntax only: types need the iPad SDK
  out=$(find SuperiorNotes LogicTests UITests Widget -name '*.swift' -print0 | xargs -0 -n 20 "$SWIFTC" -frontend -parse 2>&1 | grep "error:")
  [ -n "$out" ] && say "$out"
else
  echo "no swiftc: Swift syntax not checked"
fi
python3 Tools/ci/glasslint.py || bad=1
cp SuperiorNotes/UI/SettingsIndex.swift /tmp/settings-index.$$
python3 Tools/settings_index.py >/dev/null || bad=1
cmp -s SuperiorNotes/UI/SettingsIndex.swift /tmp/settings-index.$$ || say "Settings search was out of date: rebuilt, commit SuperiorNotes/UI/SettingsIndex.swift"
rm -f /tmp/settings-index.$$
# a key that reached a tracked file (the repo is public)
git grep -nIE -e '-----BEGIN [A-Z ]*PRIVATE KEY|workers\.dev/(mcp|up|dl|reports)/[A-Za-z0-9]{24,}' -- . ':!Tools/check.sh' && say "a secret is in the files above"
if command -v node >/dev/null; then node Tools/addons_test.mjs || bad=1; fi       # the add-ons that come with the app: run every button, check the answers
if [ -d cloud/node_modules ]; then (cd cloud && npx tsc) || bad=1; fi
[ $bad = 0 ] && echo "All checks passed"
exit $bad
