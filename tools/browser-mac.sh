#!/bin/bash
# Run on the same Mac as C3. Foreground Serve is removed when the command stops.
set -euo pipefail
cd "$(dirname "$0")/../browser"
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
  build="$HOME/Library/Developer/Xcode/DerivedData/C3BrowserHost"
  xcodebuild -project ../C3.xcodeproj -scheme C3Mac -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath "$build" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build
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
if [[ "${1:-}" == "--build" ]]; then
  open "$build/Build/Products/Debug/C3.app"
fi
echo "Open $C3_BROWSER_ORIGIN in iPhone Safari. Enter the digits shown in C3 → Safari."
echo "Leave this running. Press Control-C to stop."
"$ts" serve --https=8443 http://127.0.0.1:7431
