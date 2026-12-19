#!/bin/bash
# Run on the same Mac as C3. Foreground Serve is removed when the command stops.
set -euo pipefail
cd "$(dirname "$0")/../browser"
build="$HOME/Library/Developer/Xcode/DerivedData/C3BrowserHost"
app="$build/Build/Products/Debug/C3.app"
development_identities() {
  security find-identity -v -p codesigning 2>/dev/null |
    awk '/"Apple Development: / && length($2) == 40 && $2 ~ /^[0-9a-fA-F]+$/ && !seen[$2]++ { print $2 }'
}

# Inspect the existing product before rebuilding changes its code identity.
# Terminal's own privacy permissions say nothing about C3's access.
if [[ "${1:-}" == "--diagnose" ]]; then
  [[ -d "$app" ]] || { echo "No C3 browser build found."; exit 1; }
  echo "macOS $(sw_vers -productVersion)"
  echo "Running C3 processes: $(pgrep -x C3 | awk 'END { print NR }' || true)"
  if identities=$(development_identities); then
    printf 'Available Apple Development identities: %s\n' "$(awk 'NF { n++ } END { print n+0 }' <<< "$identities")"
  else
    echo "Could not query Apple Development identities."
  fi
  signature=$(codesign -dvvv "$app" 2>&1 || true)
  printf '%s\n' "$signature" | awk '/^(Identifier|CDHash)=/ { print }'
  if grep -q '^Signature=adhoc' <<< "$signature"; then
    echo "Signing: ad hoc (can change on rebuild)"
  elif grep -q '^Authority=' <<< "$signature"; then
    echo "Signing: certificate"
  else
    echo "Signing: unknown or unsigned"
  fi
  if codesign -dr - "$app" 2>&1 | grep -E '^designated => .*cdhash ' >/dev/null; then
    echo "Designated requirement includes a code hash. A rebuild may need new grants."
  fi
  if codesign --verify --deep --strict "$app" 2>/dev/null; then
    echo "Signature verification: passed"
  else
    echo "Signature verification: failed"
    exit 1
  fi
  exit 0
fi
if [[ "${1:-}" == "--reopen" ]]; then
  [[ -d "$app" ]] || { echo "No C3 browser build found. Run with --build once."; exit 1; }
  exec open "$app"
fi
command -v node >/dev/null || { echo "Install Node.js 24 or newer first."; exit 1; }
ts="$(command -v tailscale || echo /Applications/Tailscale.app/Contents/MacOS/Tailscale)"
[[ -x "$ts" ]] || { echo "Install Tailscale and sign in on both devices."; exit 1; }
name=$("$ts" status --json | node -e '
const status = JSON.parse(require("node:fs").readFileSync(0, "utf8"))
if (status.BackendState !== "Running") throw Error("Connect Tailscale first")
process.stdout.write(status.Self.DNSName.replace(/\.$/, ""))')
[[ "$name" =~ ^[a-zA-Z0-9.-]+\.ts\.net$ ]] || exit 1
export C3_BROWSER_ORIGIN="https://$name:8443"
if [[ "${1:-}" == "--build" ]]; then
  if pgrep -x C3 >/dev/null; then
    echo "Quit C3 from its menu bar icon before updating. Closing the window leaves C3 running."
    exit 1
  fi
  # Preserve Xcode team settings when configured. Otherwise prefer a single local
  # Apple Development identity over an ad hoc signature that changes on rebuild.
  identity=""
  signing=(build)
  if grep -Eq '^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*[A-Z0-9]+' ../Config/Local.xcconfig 2>/dev/null; then
    echo "Using the development team in Config/Local.xcconfig."
  else
    identity="${C3_SIGN_IDENTITY:-}"
    if [[ -z "$identity" ]]; then
      if ! identity=$(development_identities); then
        echo "Cannot query signing identities. Check Keychain access or set C3_SIGN_IDENTITY explicitly."
        exit 1
      fi
      if [[ "$identity" == *$'\n'* ]]; then
        echo "Multiple Apple Development identities. Set C3_SIGN_IDENTITY to the intended certificate hash."
        exit 1
      fi
      if [[ -z "$identity" && -d "$app" ]]; then
        echo "No Apple Development identity. Rebuilding ad hoc can invalidate C3's privacy grants."
        echo "Existing app preserved. Use --reopen, or configure Apple Development signing in Xcode."
        echo "To intentionally rebuild ad hoc, run C3_SIGN_IDENTITY=- bash tools/browser-mac.sh --build"
        exit 1
      fi
    fi
    if [[ -z "$identity" || "$identity" == - ]]; then
      echo "Using ad hoc signing. Reuse this build to keep permissions."
      identity=-
    else
      echo "Using a development signing identity."
    fi
    signing=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$identity" DEVELOPMENT_TEAM= build)
  fi
  xcodebuild -project ../C3.xcodeproj -scheme C3Mac -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath "$build" \
    "${signing[@]}"
  codesign --verify --deep --strict "$app"
  if [[ "${identity:-}" != - ]] && ! codesign -dvv "$app" 2>&1 | grep '^Authority=' >/dev/null; then
    echo "Expected a certificate signature. Run --diagnose before granting access."
    exit 1
  fi
fi
npm ci --ignore-scripts --no-audit --no-fund
config="$HOME/Library/Application Support/C3"
mkdir -p "$config"
node server.js &
helper=$!
cleanup() {
  kill "$helper" 2>/dev/null || true
  if [[ -f "$config/browser-origin" && "$(cat "$config/browser-origin")" == "$C3_BROWSER_ORIGIN" ]]; then
    rm -f "$config/browser-origin"
  fi
}
trap cleanup EXIT
sleep 1
kill -0 "$helper"
printf '%s' "$C3_BROWSER_ORIGIN" > "$config/browser-origin"
if [[ -d "$app" ]] && ! pgrep -x C3 >/dev/null; then
  open "$app"
fi
echo "If macOS asks you to quit C3, leave this running. In a second terminal use bash tools/browser-mac.sh --reopen."
echo "Open $C3_BROWSER_ORIGIN in iPhone Safari. Enter the digits shown in C3 → Safari."
echo "Leave this running. Press Control-C to stop."
"$ts" serve --https=8443 http://127.0.0.1:7431
