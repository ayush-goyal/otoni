#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
mkdir -p "$d"/{tools,browser,Config,bin}
cp tools/browser-mac.sh "$d/tools/"
cd "$d"
export HOME="$d" PATH="$d/bin:$PATH"
cat >bin/tailscale <<'T'
#!/bin/bash
if [[ "$1" == status ]]; then echo '{"BackendState":"Running","Self":{"DNSName":"mac.test.ts.net."}}'; fi
T
cat >bin/xcodebuild <<'T'
#!/bin/bash
echo "$@" >> "$HOME/build-args"
mkdir -p "$HOME/Library/Developer/Xcode/DerivedData/C3BrowserHost/Build/Products/Debug/C3.app"
T
cat >bin/open <<'T'
#!/bin/bash
[[ -d "$1" ]] || exit 1
echo "$1" >> "$HOME/open-args"
T
cat >bin/node <<'T'
#!/bin/bash
if [[ "$1" == server.js ]]; then exec sleep 15; else cat >/dev/null; echo mac.test.ts.net; fi
T
cat >bin/security <<'T'
#!/bin/bash
if [[ -f "$HOME/locked" ]]; then exit 1; fi
if [[ -f "$HOME/multiple" ]]; then echo '  2) BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB "Apple Development: Other"'; fi
if [[ -f "$HOME/cert" ]]; then echo '  1) AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA "Apple Development: Test"'; fi
T
printf '#!/bin/bash\nexit 0\n' >bin/npm
printf '#!/bin/bash\n[[ -f "$HOME/running" ]]\n' >bin/pgrep
cat >bin/codesign <<'T'
#!/bin/bash
case "$1" in
  --verify) [[ ! -f "$HOME/invalid" ]] ;;
  -dr) echo 'designated => cdhash H"1234"' ;;
  *) if [[ -f "$HOME/cert" ]]; then echo 'Authority=Private Name'; else echo 'Signature=adhoc'; fi ;;
esac
T
printf '#!/bin/bash\necho 27.2.1\n' >bin/sw_vers
chmod +x bin/*
bash tools/browser-mac.sh --build >/dev/null
grep -q 'CODE_SIGN_IDENTITY=- ' build-args
if bash tools/browser-mac.sh --build >/dev/null; then exit 1; fi
report=$(bash tools/browser-mac.sh --diagnose)
[[ $report == *"identities: 0"* && $report == *"ad hoc"* && $report == *"code hash"* ]]
touch locked
if bash tools/browser-mac.sh --build >/dev/null; then exit 1; fi
rm locked
touch cert multiple
if bash tools/browser-mac.sh --build >/dev/null; then exit 1; fi
report=$(bash tools/browser-mac.sh --diagnose)
[[ $report == *"identities: 2"* && $report != *"Private Name"* ]]
rm multiple
touch invalid
if bash tools/browser-mac.sh --diagnose >/dev/null; then exit 1; fi
rm invalid
bash tools/browser-mac.sh --build >/dev/null
grep -q 'CODE_SIGN_IDENTITY=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA ' build-args
echo 'DEVELOPMENT_TEAM = ABC1234567' >Config/Local.xcconfig
bash tools/browser-mac.sh --build >/dev/null
if tail -1 build-args | grep -q CODE_SIGN; then exit 1; fi
touch running
if bash tools/browser-mac.sh --build >/dev/null; then exit 1; fi
rm running
bash tools/browser-mac.sh --reopen
bash tools/browser-mac.sh >/dev/null
[[ $(wc -l <build-args) == 3 && $(wc -l <open-args) == 5 && $(sort -u open-args | wc -l) == 1 ]]
echo 'Passed: configured team, single identity, ad hoc rebuild protection, ambiguous or unavailable identities, diagnostics, running app protection, reopen and reuse'
