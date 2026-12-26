#!/usr/bin/env bash
# Lets a real copy of the app update itself from a server on this Mac: a good update must arrive, a changed ZIP
# and a list without signature must not. Needs dist/PaperlessMac.app. Only for CI, as it changes the settings of
# the app and ends it.
set -euo pipefail

if [[ "${GITHUB_ACTIONS:-}" != "true" ]]; then
  echo "ERROR: Only for GitHub Actions; it would touch the settings of your own app." >&2
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d "${RUNNER_TEMP}/update-test.XXXXXX")"
ID="de.cvl.paperless-mac"
PORT=8765
SITE="http://localhost:${PORT}"
SERVER_LOG="${WORK}/server.log"
INSTALLED="${WORK}/Programme/PaperlessMac.app"
mkdir -p "${WORK}/site" "${WORK}/new" "${WORK}/old" "${WORK}/Programme"

KEYS="$(swift "${ROOT_DIR}/scripts/update_key.swift" new)"
PRIVATE_KEY="$(sed -n 1p <<<"${KEYS}")"
PUBLIC_KEY="$(sed -n 2p <<<"${KEYS}")"

# A copy with its own version, key and list of updates.
copy_app() {
  local app="$1/PaperlessMac.app" plist
  ditto "${ROOT_DIR}/dist/PaperlessMac.app" "${app}"
  plist="${app}/Contents/Info.plist"
  plutil -replace CFBundleShortVersionString -string "$2" "${plist}"
  plutil -replace CFBundleVersion -string "$3" "${plist}"
  plutil -replace SUPublicEDKey -string "${PUBLIC_KEY}" "${plist}"
  plutil -replace SUFeedURL -string "${SITE}/appcast.xml" "${plist}"
  plutil -replace NSAppTransportSecurity -json '{"NSAllowsArbitraryLoads":true}' "${plist}"
  codesign --force --sign - "${app}"
}
copy_app "${WORK}/old" 1.0.0 1
copy_app "${WORK}/new" 99.0.0 999

(cd "${WORK}/new" && ditto -c -k --sequesterRsrc --keepParent PaperlessMac.app "${WORK}/good.zip")
printf '## Neu\n- **Test** & `Code`\n' > "${WORK}/notes.md"
SPARKLE_PRIVATE_KEY="${PRIVATE_KEY}" python3 "${ROOT_DIR}/scripts/make_appcast.py" \
  --app "${WORK}/new/PaperlessMac.app" --zip "${WORK}/good.zip" --url "${SITE}/app.zip" \
  --notes "${WORK}/notes.md" --output "${WORK}/good.xml"

python3 -u -m http.server "${PORT}" --bind 127.0.0.1 --directory "${WORK}/site" > "${SERVER_LOG}" 2>&1 &
SERVER=$!
trap 'kill "${SERVER}" 2>/dev/null || true; pkill -x PaperlessMac || true' EXIT

installed_version() { plutil -extract CFBundleShortVersionString raw "${INSTALLED}/Contents/Info.plist" 2>/dev/null || true; }

# wait_for <seconds> <command…>
wait_for() {
  local left="$1"; shift
  until "$@"; do
    (( left-- > 0 )) || return 1
    sleep 1
  done
}
was_loaded() { grep -q "GET /$1 .* 200" "${SERVER_LOG}"; }
has_ended() { ! pgrep -x PaperlessMac > /dev/null; }
has_version() { [[ "$(installed_version)" == "$1" ]]; }

fail() {
  echo "ERROR: $1" >&2
  cat "${SERVER_LOG}" >&2
  log show --last 3m --style compact --predicate 'process == "PaperlessMac" OR process == "Autoupdate" OR process == "Updater"' 2>/dev/null \
    | grep -i -E "sparkle|update" | tail -60 >&2 || true
  exit 1
}

# Puts the old app in place and starts it. It downloads by itself, and installs when it ends.
start_old_app() {
  rm -rf "${INSTALLED}"
  ditto "${WORK}/old/PaperlessMac.app" "${INSTALLED}"
  rm -rf "${HOME}/Library/Caches/${ID}"
  defaults delete "${ID}" > /dev/null 2>&1 || true
  defaults write "${ID}" SUAutomaticallyUpdate -bool YES
  : > "${SERVER_LOG}"
  open "${INSTALLED}"
}
end_app() {
  pkill -x PaperlessMac || fail "The app was not running any more"
  wait_for 15 has_ended || fail "The app did not end"
}

echo "=== 1. A signed update replaces the app ==="
cp "${WORK}/good.zip" "${WORK}/site/app.zip"
cp "${WORK}/good.xml" "${WORK}/site/appcast.xml"
start_old_app
wait_for 60 was_loaded app.zip || fail "The update was not downloaded"
sleep 10
has_version 1.0.0 || fail "The update was installed while the app was running"
end_app
wait_for 40 has_version 99.0.0 || fail "The update was not installed, still $(installed_version)"
codesign --verify --deep --strict "${INSTALLED}"
[[ "$(find "${WORK}/Programme" -maxdepth 1 -name '*.app' | wc -l | tr -d ' ')" == 1 ]] || fail "A second copy was left"
open "${INSTALLED}"
sleep 4
pgrep -x PaperlessMac > /dev/null || fail "The updated app does not start"
end_app
echo "OK"

echo "=== 2. A changed ZIP is refused ==="
python3 - "${WORK}/site/app.zip" <<'PY'
import sys
data = bytearray(open(sys.argv[1], "rb").read())
data[len(data) // 2] ^= 1
open(sys.argv[1], "wb").write(data)
PY
start_old_app
wait_for 60 was_loaded app.zip || fail "The changed update was not downloaded, so nothing was tested"
sleep 10
end_app
sleep 12
has_version 1.0.0 || fail "A changed ZIP was installed"
echo "OK"

echo "=== 3. A changed list of updates is refused ==="
cp "${WORK}/good.zip" "${WORK}/site/app.zip"
sed 's/99\.0\.0/99.0.1/g' "${WORK}/good.xml" > "${WORK}/site/appcast.xml"
start_old_app
wait_for 60 was_loaded appcast.xml || fail "The list was not loaded, so nothing was tested"
sleep 8
if was_loaded app.zip; then fail "The app trusted a changed list"; fi
end_app
echo "OK"
