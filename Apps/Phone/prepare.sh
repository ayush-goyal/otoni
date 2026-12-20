#!/usr/bin/env bash
# Assemble a pinned experimental target separately from the installed C3 client.
set -euo pipefail
cd "$(dirname "$0")"
here="$PWD"
rev=7203969d2e96a66694d8baa9103a905881eb4089
cache="$here/.build"
repo="$cache/upstream.git"
mkdir -p "$cache"
if [[ ! -d "$repo" ]]; then git init -q --bare "$repo"; fi
if ! git --git-dir="$repo" cat-file -e "$rev^{commit}" 2>/dev/null; then
  git --git-dir="$repo" fetch --depth=1 https://github.com/anandx/skydive-ios.git "$rev"
fi
stage=$(mktemp -d "$cache/phone.XXXXXXXX")
git --git-dir="$repo" archive "$rev" | tar -xf - -C "$stage"
cd "$stage"
git --git-dir="$repo" --work-tree="$stage" apply "$here/phone.patch"
cp "$here"/{NOTICE,THIRD_PARTY_NOTICES.md,project.yml} .
cp "$here/C3NetworkNotice.swift" Examples/CellUseDemo/
icon="$here/../iOS/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
cp "$icon" Examples/CellUseDemo/App.xcassets/AppIcon.appiconset/Skydive.png
cp "$icon" Examples/CellUseDemo/SkydiveHero.png
cp "$icon" Examples/SharedBrand/Brand.xcassets/SkydiveIcon.imageset/Icon.png
# The C3 emblem uses a rounded rectangle in place of the upstream mask.
rm Examples/SharedBrand/Brand.xcassets/SkydiveMark.imageset/{Contents.json,SkydiveMark.svg}
rmdir Examples/SharedBrand/Brand.xcassets/SkydiveMark.imageset
if [[ -f "$here/Local.xcconfig" ]]; then cp "$here/Local.xcconfig" Config/; fi
python3 Scripts/test-bootstrap.py >&2
printf '%s\n' "$stage"
