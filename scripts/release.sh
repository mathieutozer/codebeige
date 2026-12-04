#!/usr/bin/env bash
#
# release.sh: build Code Beige, sign it with Developer ID, notarize, staple, zip, sign the zip for
# Sparkle and publish it on Code Beige's service (codebeige.mathieutozer.com), where the website's
# Download button and installed copies' update checks find it.
#
# One app, for Apple silicon only: Code Beige
# needs macOS 26, which only four Intel Macs run (and none we can test on), so Intel can come
# back as a beta if someone asks. Two channels: "stable"
# (offered to everyone, and what /download gives) and "beta" (offered to copies that turned on
# Settings › Updates › "Get beta versions", and what /download/beta gives).
#
# One-time setup (scripts/release.sh --check says what's missing):
#   1. A "Developer ID Application" certificate in the login keychain.
#   2. Notary credentials in the login keychain:
#        xcrun notarytool store-credentials codebeige-notary --apple-id <apple id> \
#          --team-id H23953S93T --password <app-specific password> \
#          --keychain ~/Library/Keychains/login.keychain-db
#      (or NOTARY_PROFILE=<an existing profile> for the same Apple ID and team).
#   3. Sparkle's EdDSA key, in the login keychain under the account "codebeige" (once):
#        Tuist/.build/artifacts/sparkle/Sparkle/bin/generate_keys --account codebeige
#      It prints the public key: that's sparklePublicKey in Project.swift. Never make a new one
#      once a release is out: installed copies only trust this one.
#   4. The service's upload token at ~/.config/codebeige/upload-token (its UPLOAD_TOKEN secret).
#
# Versions:
#   - The version (N.N.N) is MARKETING_VERSION in App/Version.xcconfig. Bump it deliberately:
#       scripts/release.sh bump patch|minor|major      (edits the file; you commit it)
#   - The build number is the commit count of HEAD, so it rises with every commit; Sparkle
#     compares build numbers, so a later beta or release always wins, whatever its channel.
#   - Every release is one commit: the app's Info.plist carries GitCommitSHA, the service keeps
#     the full SHA, and a tag codebeige-<version>-<build> is made on it and pushed. Publishing needs a
#     clean tree, and the commit pushed: on origin/main for stable, any pushed branch for a beta.
#
# Usage:
#   scripts/release.sh                         # stable: build, sign, notarize, publish
#   scripts/release.sh --channel beta          # a beta
#   scripts/release.sh --notes "Fixes …"       # release notes (lines starting "- " are a list)
#   scripts/release.sh --notes-file notes.txt
#   scripts/release.sh --no-upload             # stop after the notarized zip (build/release/)
#   scripts/release.sh --no-notarize           # sign only: a quick local check, NOT shareable
#   scripts/release.sh --skip-build            # reuse the last build
#   scripts/release.sh --upload-only           # publish the last build's zip (with THAT build's facts)
#   scripts/release.sh --upload-only --channel stable   # promote the beta you tested: the same zip
#   scripts/release.sh --check                 # check the one-time setup and stop
#   scripts/release.sh bump minor              # 0.1.0 → 0.2.0
#   scripts/release.sh downloads               # how many times each release has been downloaded
# Environment: CODEBEIGE_SERVICE_URL (default https://codebeige.mathieutozer.com),
# CODEBEIGE_DEVELOPER_ID, CODEBEIGE_TEAM_ID, NOTARY_PROFILE, SPARKLE_ACCOUNT, SPARKLE_BIN.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT="$REPO/build/release"
# A Release build, not an archive: the app links CodeEdit's static frameworks with -force_load
# $(BUILT_PRODUCTS_DIR)/…, which archive builds lay out as symlinks Xcode's input check can't
# follow ("Build input files cannot be found"). DEPLOYMENT_POSTPROCESSING strips it as an archive
# would.
BUILT_APP="$OUT/DerivedData/Build/Products/Release/Code Beige.app"
VERSION_FILE="$REPO/App/Version.xcconfig"
BUILD_INFO="$OUT/build-info.json"
ENTITLEMENTS="$REPO/App/macOS/MacApp.entitlements"
APP_NAME="Code Beige.app"

TEAM_ID="${CODEBEIGE_TEAM_ID:-H23953S93T}"
IDENTITY="${CODEBEIGE_DEVELOPER_ID:-Developer ID Application: Mathieu Tozer ($TEAM_ID)}"
NOTARY_PROFILE="${NOTARY_PROFILE:-codebeige-notary}"
NOTARY_KEYCHAIN="${NOTARY_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"
SPARKLE_ACCOUNT="${SPARKLE_ACCOUNT:-codebeige}"
SERVICE_URL="${CODEBEIGE_SERVICE_URL:-https://codebeige.mathieutozer.com}"
TOKEN_FILE="${CODEBEIGE_UPLOAD_TOKEN_FILE:-$HOME/.config/codebeige/upload-token}"

bold() { printf '\033[1m%s\033[0m\n' "$1"; }
fail() { printf '\033[1;31m✗ %s\033[0m\n' "$1" >&2; exit 1; }

read_version() {
  sed -n -E 's/^MARKETING_VERSION[[:space:]]*=[[:space:]]*([0-9]+\.[0-9]+\.[0-9]+)[[:space:]]*$/\1/p' "$VERSION_FILE"
}
VERSION="$(read_version)"
[ -n "$VERSION" ] || fail "no 'MARKETING_VERSION = N.N.N' line in $VERSION_FILE"
BUILD_NUMBER="$(git -C "$REPO" rev-list --count HEAD)"
CHANNEL=stable
CHANNEL_SET=false
NOTES="$(git -C "$REPO" log -1 --format=%s)"
NOTES_SET=false
SKIP_BUILD=false
UPLOAD_ONLY=false
NOTARIZE=true
UPLOAD=true
CHECK_ONLY=false

if [ "${1:-}" = "bump" ]; then
  IFS=. read -r major minor patch <<< "$VERSION"
  case "${2:-}" in
    patch) patch=$((patch + 1)) ;;
    minor) minor=$((minor + 1)); patch=0 ;;
    major) major=$((major + 1)); minor=0; patch=0 ;;
    *) fail "usage: scripts/release.sh bump patch|minor|major" ;;
  esac
  new="$major.$minor.$patch"
  sed -i '' -E "s/^(MARKETING_VERSION[[:space:]]*=[[:space:]]*)[0-9.]+/\1$new/" "$VERSION_FILE"
  [ "$(read_version)" = "$new" ] || fail "couldn't update $VERSION_FILE"
  bold "Code Beige $VERSION → $new"
  echo "  Commit it, so the release is built from a clean tree:"
  echo "    git commit -m \"Version $new\" App/Version.xcconfig"
  exit 0
fi

if [ "${1:-}" = "downloads" ]; then
  [ -s "$TOKEN_FILE" ] || fail "no upload token at $TOKEN_FILE (the service's UPLOAD_TOKEN)"
  headers="$(mktemp)"; listing="$(mktemp)"
  trap 'rm -f "$headers" "$listing"' EXIT
  printf 'Authorization: Bearer %s\n' "$(tr -d '[:space:]' < "$TOKEN_FILE")" > "$headers"
  curl -fsS -H "@$headers" "$SERVICE_URL/api/releases" -o "$listing" || fail "couldn't read $SERVICE_URL/api/releases"
  python3 - "$listing" <<'EOF'
import datetime, json, sys
listing = json.load(open(sys.argv[1]))
channels = {r['name']: r['channel'] for r in listing['releases']}
builds = {r['name']: r['build'] for r in listing['releases']}
week = {(datetime.datetime.now(datetime.timezone.utc).date() - datetime.timedelta(days=n)).isoformat() for n in range(7)}
rows = []
for name, days in listing.get('downloads', {}).items():
    total = lambda source, only=None: sum(c.get(source, 0) for day, c in days.items() if only is None or day in only)
    rows.append((builds.get(name, 0), name, channels.get(name, 'removed'), total('site', week), total('site'), total('update', week), total('update')))
if not rows:
    sys.exit('No downloads counted yet.')
print('Downloads begun (days in UTC)       from the website      as updates')
print('                                     7 days     all      7 days     all')
for _, name, channel, site7, site, update7, update in sorted(rows, reverse=True):
    print(f'  {name:<26}{channel:<8}{site7:>7}{site:>8}{update7:>12}{update:>8}')
EOF
  exit 0
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --channel|--notes|--notes-file) [ $# -ge 2 ] || fail "$1 needs a value" ;;
  esac
  case "$1" in
    --channel)
      case "$2" in stable|beta) CHANNEL="$2"; CHANNEL_SET=true ;; *) fail "--channel is stable or beta (got '$2')" ;; esac
      shift 2 ;;
    --notes) NOTES="$2"; NOTES_SET=true; shift 2 ;;
    --notes-file) [ -f "$2" ] || fail "--notes-file: no such file $2"; NOTES="$(cat "$2")"; NOTES_SET=true; shift 2 ;;
    --skip-build) SKIP_BUILD=true; shift ;;
    --no-notarize) NOTARIZE=false; UPLOAD=false; shift ;;
    --no-upload) UPLOAD=false; shift ;;
    --upload-only) UPLOAD_ONLY=true; SKIP_BUILD=true; shift ;;
    --check) CHECK_ONLY=true; shift ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) fail "unknown option: $1" ;;
  esac
done
[ "$UPLOAD_ONLY" = false ] || [ "$UPLOAD" = true ] || fail "--upload-only conflicts with --no-upload and --no-notarize"

# MARK: - Keychain-safe commands

# run_with_deadline SECONDS CMD [ARGS…]: runs CMD with stdin closed and passes its stdout and exit
# status through, killing it after SECONDS (exit 124). Its stderr is shown only when it fails.
# Everything that reads the keychain goes through this, so an access prompt fails the run
# instead of hanging it, and key material on stdout is only ever handed to the caller.
run_with_deadline() {
  python3 - "$@" <<'PY'
import os, signal, subprocess, sys
secs, cmd = float(sys.argv[1]), sys.argv[2:]
p = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                     text=True, errors="replace", start_new_session=True)
timed_out = False
try:
    out, err = p.communicate(timeout=secs)
except subprocess.TimeoutExpired:
    os.killpg(p.pid, signal.SIGKILL)
    out, err = p.communicate()
    timed_out = True
if timed_out or p.returncode != 0:
    if err.strip():
        sys.stderr.write(err if err.endswith("\n") else err + "\n")
    if timed_out:
        sys.stderr.write("%s timed out after %gs\n" % (os.path.basename(cmd[0]), secs))
if timed_out:
    sys.exit(124)
sys.stdout.write(out)
sys.exit(p.returncode if p.returncode >= 0 else 1)
PY
}

# Sparkle's tools come with its package (Tuist resolves it into Tuist/.build).
find_sparkle_bin() {
  local dir
  for dir in "${SPARKLE_BIN:-}" "$REPO/Tuist/.build/artifacts/sparkle/Sparkle/bin"; do
    [ -n "$dir" ] && [ -x "$dir/sign_update" ] && [ -x "$dir/generate_keys" ] && { printf '%s' "$dir"; return 0; }
  done
  return 1
}

# MARK: - Preflight

preflight() {
  local ok=true bin
  if [ "$IDENTITY" = "-" ]; then
    echo "  · ad-hoc signing (CODEBEIGE_DEVELOPER_ID=-): for trying the script, never for release"
  elif security find-identity -v -p codesigning | grep -qF "$IDENTITY"; then
    echo "  ✓ signing identity: $IDENTITY"
  else
    echo "  ✗ '$IDENTITY' isn't in the keychain"; ok=false
  fi
  if [ "$NOTARIZE" = true ]; then
    if xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" --keychain "$NOTARY_KEYCHAIN" >/dev/null 2>&1; then
      echo "  ✓ notary profile: $NOTARY_PROFILE"
    else
      echo "  ✗ no working notarytool profile '$NOTARY_PROFILE'. Make one with:"
      echo "      xcrun notarytool store-credentials $NOTARY_PROFILE --apple-id <apple id> --team-id $TEAM_ID --password <app-specific password> --keychain $NOTARY_KEYCHAIN"
      ok=false
    fi
  fi
  if [ "$UPLOAD" = true ]; then
    if [ -s "$TOKEN_FILE" ]; then echo "  ✓ upload token: $TOKEN_FILE"; else echo "  ✗ no upload token at $TOKEN_FILE (the service's UPLOAD_TOKEN)"; ok=false; fi
    if bin="$(find_sparkle_bin)"; then
      if run_with_deadline 20 "$bin/generate_keys" --account "$SPARKLE_ACCOUNT" -p >/dev/null; then
        echo "  ✓ Sparkle key in the keychain (account $SPARKLE_ACCOUNT)"
      else
        echo "  ✗ no Sparkle key for account '$SPARKLE_ACCOUNT' (or the keychain didn't answer). Make it once with: $bin/generate_keys --account $SPARKLE_ACCOUNT"; ok=false
      fi
    else
      echo "  ✗ Sparkle's tools aren't there yet: run scripts/generate.sh (it resolves the packages)"; ok=false
    fi
  fi
  command -v mise >/dev/null || { echo "  ✗ mise isn't installed (scripts/generate.sh runs Tuist through it)"; ok=false; }
  [ "$ok" = true ] || fail "Preflight failed."
}

bold "Code Beige release: $VERSION (build $BUILD_NUMBER), $CHANNEL"
preflight
[ "$CHECK_ONLY" = false ] || { bold "✓ Setup looks good."; exit 0; }
mkdir -p "$OUT"

# MARK: - Which commit is this?

if [ "$UPLOAD_ONLY" = true ]; then
  [ -f "$BUILD_INFO" ] || fail "--upload-only, but there's no $BUILD_INFO: build first"
  REQUESTED_CHANNEL="$CHANNEL"
  eval "$(python3 - "$BUILD_INFO" <<'PY'
import json, shlex, sys
info = json.load(open(sys.argv[1]))
for key, var in [("version", "VERSION"), ("build", "BUILD_NUMBER"), ("sha", "GIT_SHA"), ("shortSha", "SHORT_SHA"),
                 ("channel", "CHANNEL"), ("dirty", "DIRTY"), ("notes", "STORED_NOTES")]:
    print(var + "=" + shlex.quote(str(info[key])))
PY
)"
  [ "$NOTES_SET" = true ] || NOTES="$STORED_NOTES"
  # --channel stable promotes the tested beta: the same zip, now offered to everyone.
  [ "$CHANNEL_SET" = false ] || CHANNEL="$REQUESTED_CHANNEL"
  [ "$DIRTY" = "False" ] || fail "the last build was made from a dirty tree: refusing to publish it"
  echo "  Publishing the last build: $VERSION ($BUILD_NUMBER) @ $SHORT_SHA, $CHANNEL"
else
  GIT_SHA="$(git -C "$REPO" rev-parse HEAD)"
  SHORT_SHA="$(git -C "$REPO" rev-parse --short=9 HEAD)"
  DIRTY=False
  # Services/ (the website and the service) isn't in the app, so edits there don't make it dirty.
  if [ -n "$(git -C "$REPO" status --porcelain --untracked-files=no -- . ':(exclude)Services')" ]; then
    DIRTY=True
    [ "$UPLOAD" = false ] || { git -C "$REPO" status --short --untracked-files=no -- . ':(exclude)Services' >&2; fail "uncommitted changes: a release is one exact commit. Commit first (or use --no-upload)."; }
    echo "  ⚠ uncommitted changes: this build is ${SHORT_SHA}-dirty and can't be published"
  fi
  # Untracked files where the app is built from would be in the build but not in the commit.
  untracked="$(git -C "$REPO" status --porcelain --untracked-files=normal -- App Package Tuist Project.swift Workspace.swift | grep '^??' || true)"
  if [ "$UPLOAD" = true ] && [ -n "$untracked" ]; then
    echo "$untracked" >&2
    fail "untracked files in the app's sources: commit or remove them (or use --no-upload)"
  fi
fi
if [ "$UPLOAD" = true ]; then
  GIT_TERMINAL_PROMPT=0 git -C "$REPO" fetch --quiet origin || fail "couldn't fetch origin, so can't tell whether $SHORT_SHA is pushed"
  if [ "$CHANNEL" = stable ]; then
    git -C "$REPO" merge-base --is-ancestor "$GIT_SHA" origin/main || fail "$SHORT_SHA isn't on origin/main: a stable release must be. Push it, or release it as --channel beta."
  else
    [ -n "$(git -C "$REPO" branch -r --contains "$GIT_SHA")" ] || fail "$SHORT_SHA isn't on any pushed branch: push it first, so the release's commit can be found"
  fi
fi
EXPECTED_SHA="$SHORT_SHA"
[ "$DIRTY" = "False" ] || EXPECTED_SHA="${SHORT_SHA}-dirty"
STAGE="$OUT/stage"
APP="$STAGE/$APP_NAME"
ZIP_NAME="CodeBeige-${VERSION}-${BUILD_NUMBER}.zip"
ZIP="$OUT/$ZIP_NAME"

# MARK: - 1. Build (Apple silicon, Release, unsigned)

if [ "$SKIP_BUILD" = false ]; then
  bold "[1] Building (Apple silicon, Release)…"
  "$REPO/scripts/generate.sh" > "$OUT/generate.log" 2>&1 || fail "generating the project failed: $OUT/generate.log"
  rm -rf "$BUILT_APP" "$BUILT_APP.dSYM"
  # Unsigned: every piece is signed with Developer ID below.
  if ! xcodebuild build -workspace "$REPO/CodeBeige.xcworkspace" -scheme CodeBeige \
      -configuration Release -destination 'generic/platform=macOS' \
      -derivedDataPath "$OUT/DerivedData" -skipMacroValidation DEPLOYMENT_POSTPROCESSING=YES ARCHS=arm64 \
      MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
      CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS= \
      > "$OUT/build.log" 2>&1; then
    grep -E "error:" "$OUT/build.log" | head -20 >&2 || true
    fail "the build failed: $OUT/build.log"
  fi
  [ "$(lipo -archs "$BUILT_APP/Contents/MacOS/Code Beige")" = arm64 ] || fail "the app isn't arm64 only"
  # The symbols, for reading crash reports from this release.
  if [ -d "$BUILT_APP.dSYM" ]; then
    rm -rf "$OUT/CodeBeige-$VERSION-$BUILD_NUMBER.dSYM" && ditto "$BUILT_APP.dSYM" "$OUT/CodeBeige-$VERSION-$BUILD_NUMBER.dSYM"
  fi
  echo "  ✓ built"
elif [ "$UPLOAD_ONLY" = false ]; then
  [ -d "$BUILT_APP" ] || fail "--skip-build, but there's no build at $BUILT_APP"
  bold "[1] Reusing the last build"
fi

if [ "$UPLOAD_ONLY" = false ]; then
  python3 - "$BUILD_INFO" "$VERSION" "$BUILD_NUMBER" "$GIT_SHA" "$SHORT_SHA" "$CHANNEL" "$DIRTY" "$NOTES" <<'PY'
import datetime, json, sys
info = dict(zip(["version", "build", "sha", "shortSha", "channel", "dirty", "notes"], sys.argv[2:]))
info["builtAt"] = datetime.datetime.now(datetime.timezone.utc).isoformat()
json.dump(info, open(sys.argv[1], "w"), indent=2)
PY
fi

# MARK: - 2. Thin, sign (inside out), check, notarize

# Sparkle ships universal: strip every Mach-O in the staged app to arm64 (before signing, as it
# changes the bytes), and check nothing else is left.
thin_to_arm64() {
  local file archs mode
  while IFS= read -r -d '' file; do
    archs="$(lipo -archs "$file" 2>/dev/null)" || continue   # not a Mach-O
    [ "$archs" = arm64 ] && continue
    case " $archs " in *" arm64 "*) ;; *) fail "$file has no arm64 code (has: $archs)" ;; esac
    mode="$(stat -f %Lp "$file")"
    lipo -thin arm64 -output "$file.thin" "$file"
    chmod "$mode" "$file.thin"
    mv "$file.thin" "$file"
  done < <(find "$APP" -type f -print0)
  while IFS= read -r -d '' file; do
    archs="$(lipo -archs "$file" 2>/dev/null)" || continue
    [ "$archs" = arm64 ] || fail "$file still has: $archs"
  done < <(find "$APP" -type f -print0)
}

sign() { codesign --force --sign "$IDENTITY" --options runtime --timestamp "$@"; }
[ "$IDENTITY" != "-" ] || sign() { codesign --force --sign - --options runtime "$@"; }

# Sparkle's nested code first, deepest first, before the framework seals it.
# --preserve-metadata=entitlements keeps Downloader.xpc's network entitlement.
sign_sparkle() {
  local fw="$1" v item
  v="$(cd "$fw/Versions/Current" 2>/dev/null && pwd -P)" || fail "Sparkle.framework has no Versions/Current"
  for item in "$v/XPCServices/Installer.xpc" "$v/XPCServices/Downloader.xpc" "$v/Autoupdate" "$v/Updater.app"; do
    [ -e "$item" ] || fail "Sparkle's $item is missing: its layout changed, so update sign_sparkle"
    if [ "$IDENTITY" = "-" ]; then
      codesign --force --sign - --options runtime --preserve-metadata=entitlements "$item"
    else
      codesign --force --sign "$IDENTITY" --options runtime --timestamp --preserve-metadata=entitlements "$item"
    fi
  done
  sign "$fw"
}

# The signed app must be exactly this release: version, build and commit, and its minimum macOS.
check_identity() {
  local plist="$APP/Contents/Info.plist" got_version got_build got_sha
  got_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")"
  got_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")"
  got_sha="$(/usr/libexec/PlistBuddy -c 'Print :GitCommitSHA' "$plist" 2>/dev/null || echo missing)"
  [ "$got_version" = "$VERSION" ] && [ "$got_build" = "$BUILD_NUMBER" ] || fail "the app says $got_version ($got_build), not $VERSION ($BUILD_NUMBER)"
  [ "$got_sha" = "$EXPECTED_SHA" ] || fail "the app was built from '$got_sha', not $EXPECTED_SHA: the build is stale, so build without --skip-build"
  [ -n "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$plist" 2>/dev/null)" ] || fail "the app has no SUPublicEDKey"
  echo "  ✓ signed: $got_version ($got_build) @ $got_sha"
}

if [ "$UPLOAD_ONLY" = false ]; then
  bold "[2] Signing with ${IDENTITY}…"
  rm -rf "$STAGE" && mkdir -p "$STAGE"
  ditto "$BUILT_APP" "$APP"
  rm -f "$APP/Contents/embedded.provisionprofile"
  thin_to_arm64
  if [ "$UPLOAD" = true ] && grep -q 'SPARKLE_PUBLIC_KEY_PENDING' "$APP/Contents/Info.plist"; then
    fail "the app's SUPublicEDKey is still the placeholder: set sparklePublicKey in Project.swift (see setup step 3)"
  fi
  for fw in "$APP"/Contents/Frameworks/*; do
    [ -e "$fw" ] || continue
    if [ "$(basename "$fw")" = "Sparkle.framework" ]; then sign_sparkle "$fw"; else sign "$fw"; fi
  done
  main="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Contents/Info.plist")"
  while IFS= read -r -d '' helper; do sign "$helper"; done < <(find "$APP/Contents/MacOS" -maxdepth 1 -type f ! -name "$main" -print0)
  sign --entitlements "$ENTITLEMENTS" "$APP"
  codesign --verify --deep --strict --verbose=1 "$APP"
  check_identity

  if [ "$NOTARIZE" = true ]; then
    bold "[3] Notarizing (usually 2–10 minutes)…"
    submit="$OUT/notarize.zip"; log="$OUT/notary.log"
    rm -f "$submit"; ditto -c -k --keepParent "$APP" "$submit"
    xcrun notarytool submit "$submit" --keychain-profile "$NOTARY_PROFILE" --keychain "$NOTARY_KEYCHAIN" \
      --wait --timeout 30m 2>&1 | tee "$log" || fail "notarytool failed: $log"
    if ! grep -qE '^ *status: Accepted' "$log"; then
      id="$(grep -oE 'id: [a-f0-9-]{36}' "$log" | head -1 | awk '{print $2}')"
      [ -z "$id" ] || xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" --keychain "$NOTARY_KEYCHAIN" || true
      fail "notarization wasn't accepted"
    fi
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP"
    /usr/sbin/spctl -a -vvv -t exec "$APP"
    echo "  ✓ notarized and stapled; Gatekeeper accepts it"
  else
    bold "[3] Not notarizing (--no-notarize): this build WON'T open cleanly on other Macs"
  fi

  bold "[4] Packaging ${ZIP_NAME}…"
  rm -f "$ZIP" "$ZIP.edsig"   # a new zip invalidates an earlier update signature
  ditto -c -k --keepParent "$APP" "$ZIP"   # keeps symlinks and the stapled ticket intact
  echo "  ✓ $(( $(stat -f %z "$ZIP") / 1024 / 1024 )) MB"
fi

[ "$UPLOAD" = true ] || { bold "Not published (--no-upload / --no-notarize). Zip: $ZIP"; exit 0; }

# MARK: - 5. Sign for Sparkle, upload

[ -f "$ZIP" ] || fail "there's no $ZIP to publish"
if [ "$UPLOAD_ONLY" = true ]; then
  check="$OUT/verify"; rm -rf "$check" && mkdir -p "$check"
  ditto -x -k "$ZIP" "$check"
  xcrun stapler validate "$check/$APP_NAME" >/dev/null 2>&1 || fail "$ZIP_NAME isn't notarized and stapled: refusing to publish it"
  APP="$check/$APP_NAME"
fi
MIN_MACOS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist")"
APP_KEY="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$APP/Contents/Info.plist")"

bold "[5] Signing for in-app updates…"
SPARKLE_BIN_DIR="$(find_sparkle_bin)" || fail "Sparkle's tools aren't there: run scripts/generate.sh"
keychain_key="$(run_with_deadline 20 "$SPARKLE_BIN_DIR/generate_keys" --account "$SPARKLE_ACCOUNT" -p)" ||
  fail "couldn't read the Sparkle key for account '$SPARKLE_ACCOUNT' (missing, or the keychain asked)"
[ "$keychain_key" = "$APP_KEY" ] || fail "the keychain's Sparkle key ($keychain_key) isn't the app's SUPublicEDKey ($APP_KEY): installed copies would refuse the update"
out="$(run_with_deadline 120 "$SPARKLE_BIN_DIR/sign_update" --account "$SPARKLE_ACCOUNT" "$ZIP")" ||
  fail "sign_update failed or timed out (keychain locked, or waiting for permission?)"
EDSIG="$(printf '%s' "$out" | sed -n -E 's/.*sparkle:edSignature="([^"]+)".*/\1/p')"
printf '%s' "$EDSIG" | grep -qE '^[A-Za-z0-9+/]{86}==$' || fail "unexpected sign_update output: $out"
run_with_deadline 120 "$SPARKLE_BIN_DIR/sign_update" --account "$SPARKLE_ACCOUNT" --verify "$ZIP" "$EDSIG" >/dev/null ||
  fail "the zip's update signature doesn't verify"
printf '%s' "$EDSIG" > "$ZIP.edsig"
echo "  ✓ update signature ${EDSIG:0:12}…"

bold "[6] Uploading to ${SERVICE_URL}…"
LOCAL_SHA256="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
headers="$(mktemp)"; response="$OUT/upload-response.json"
trap 'rm -f "$headers"' EXIT
# The token goes in a header file, not argv, so it never shows in `ps`.
printf 'Authorization: Bearer %s\n' "$(tr -d '[:space:]' < "$TOKEN_FILE")" > "$headers"
curl --fail-with-body --progress-bar -T "$ZIP" -H "@$headers" \
  --url-query "version=$VERSION" --url-query "build=$BUILD_NUMBER" --url-query "sha=$GIT_SHA" \
  --url-query "channel=$CHANNEL" --url-query "edsig=$EDSIG" --url-query "minimumSystemVersion=$MIN_MACOS" \
  --url-query "notes=$NOTES" "$SERVICE_URL/api/releases/$ZIP_NAME" -o "$response" ||
  { cat "$response" >&2 2>/dev/null || true; fail "the upload failed"; }
remote_sha256="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['sha256'])" "$response")"
[ "$remote_sha256" = "$LOCAL_SHA256" ] || fail "the service kept sha256 $remote_sha256, but the zip is $LOCAL_SHA256"
echo "  ✓ the service's checksum matches"

tag="codebeige-${VERSION}-${BUILD_NUMBER}"
if existing="$(git -C "$REPO" rev-parse -q --verify "refs/tags/$tag^{commit}")"; then
  [ "$existing" = "$GIT_SHA" ] || echo "  ⚠ $tag already points at ${existing:0:9}, not $SHORT_SHA"
else
  git -C "$REPO" tag -a "$tag" "$GIT_SHA" -m "Code Beige $VERSION ($BUILD_NUMBER), $CHANNEL"
fi
# The tag goes to origin, so anyone can find a download's source. It's published by now, so a
# failed push only warns. Never move a pushed tag: make a new build instead.
if git -C "$REPO" push -q origin "refs/tags/$tag" 2>/dev/null; then
  tag_note="Tagged $tag, pushed to origin."
else
  tag_note="Tagged $tag, but pushing it failed: git push origin $tag"
fi
echo
bold "✓ Published Code Beige $VERSION ($BUILD_NUMBER) @ $SHORT_SHA on the $CHANNEL channel"
if [ "$CHANNEL" = stable ]; then
  echo "  Download: $SERVICE_URL/download · offered to every installed copy"
else
  echo "  Download: $SERVICE_URL/download/beta · offered to copies with betas turned on"
fi
echo "  $tag_note"
