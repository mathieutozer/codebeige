#!/usr/bin/env bash
# screenshots-vm.sh — retake the website's screenshots inside a Tart macOS VM, from a released
# build, so this Mac's screen and windows are left alone.
#
# It runs scripts/screenshots.py in the VM (see there for the scenes), brings the captures back and
# encodes them into Services/Web/site/img. The app is the newest release on the website unless
# --app gives one; the sample is the one bundled in that app.
#
#   scripts/screenshots-vm.sh                               the newest release, beta or stable
#   scripts/screenshots-vm.sh --release stable              the newest stable release
#   scripts/screenshots-vm.sh --app build/release/Code\ Beige.app
#   scripts/screenshots-vm.sh --scenes designer,icons --appearances dark
#   scripts/screenshots-vm.sh --png DIR                     also keep the captures, as PNG, in DIR
#   scripts/screenshots-vm.sh --setup ROM DISK              once per VM: Workspace Setup, see below
#
# The VM, in ~/.config/codebeige/screenshots-vm (a shell file; or the same names in the environment):
#   VM=name           the Tart VM (required). It must be running, with its user logged in at the
#                     desktop, Remote Login on, and Screen Recording allowed for SSH sessions.
#   VM_USER, VM_PASSWORD   its login (default admin / admin, as Tart's images have).
#   VM_LOCK=path      a lock file to hold for the run, when other scripts use the VM's screen too.
#   VM_PAUSE, VM_RESUME    commands to run in the VM before and after, e.g. to stop and start a
#                     CI runner there. VM_PAUSE runs again after each restart.
#   VM_DISPLAY=WxH    the display for the run, in points (default 1920x1440).
#
# The display: the screenshots are 2× (Retina) pictures of 1456-point windows, and a Tart VM's
# display is as many pixels as `tart set --display` gave it. So for the run the VM gets a display
# of VM_DISPLAY points at 2×, which takes a restart, and its own display back (another restart)
# afterwards. Both restarts wait for VM_PAUSE, so nothing running there is cut off. The VM must
# come back by itself after `tart stop` (a launchd agent with KeepAlive), or be one this script
# may start with `tart run --no-graphics`.
#
# Workspace Setup: the preview and emulator scenes build the sample, so the VM needs the Classic
# toolchain, the emulator, a Mac ROM and a startup disk, in its ~/.codebeige. --setup ROM DISK
# copies the two files in and runs the app's own setup there (about ten minutes). For the emulator
# scene the disk should be one that already opens Beige Link at startup, such as a working
# ~/.codebeige/machine/system.dsk; this Mac's ~/.codebeige/shared/Beige Link is copied in beside it.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${CODEBEIGE_SHOTS_CONFIG:-$HOME/.config/codebeige/screenshots-vm}"
# shellcheck disable=SC1090
[ -f "$CONFIG" ] && . "$CONFIG"
VM="${VM:-}"
VM_USER="${VM_USER:-admin}"
VM_PASSWORD="${VM_PASSWORD:-admin}"
VM_LOCK="${VM_LOCK:-}"
VM_PAUSE="${VM_PAUSE:-}"
VM_RESUME="${VM_RESUME:-}"
VM_DISPLAY="${VM_DISPLAY:-1920x1440}"
SITE="${CODEBEIGE_SITE:-https://codebeige.mathieutozer.com}"
WORK=/tmp/codebeige-shots   # in the VM
TMP="${TMPDIR:-/tmp}"; TMP="${TMP%/}"

fail() { echo "✗ $*" >&2; exit 1; }
info() { echo "▶ $*"; }

RELEASE=beta APP="" SCENES="" APPEARANCES="" KEEP="" SETUP_ROM="" SETUP_DISK=""
ARGS=("$@")
while [ $# -gt 0 ]; do
  case "$1" in
    --release) [ $# -ge 2 ] || fail "--release needs beta or stable"; RELEASE="$2"; shift ;;
    --app) [ $# -ge 2 ] || fail "--app needs a path"; APP="$2"; shift ;;
    --scenes) [ $# -ge 2 ] || fail "--scenes needs a list"; SCENES="$2"; shift ;;
    --appearances) [ $# -ge 2 ] || fail "--appearances needs a list"; APPEARANCES="$2"; shift ;;
    --png) [ $# -ge 2 ] || fail "--png needs a folder"; KEEP="$2"; shift ;;
    --setup) [ $# -ge 3 ] || fail "--setup needs a ROM and a disk"; SETUP_ROM="$2"; SETUP_DISK="$3"; shift 2 ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
    *) fail "unknown option $1 (see --help)" ;;
  esac
  shift
done
case "$RELEASE" in beta|stable) ;; *) fail "--release is beta or stable (got '$RELEASE')" ;; esac
[ -z "$APP" ] || [ -d "$APP" ] || fail "no app at $APP"
for file in "$SETUP_ROM" "$SETUP_DISK"; do [ -z "$file" ] || [ -f "$file" ] || fail "no file at $file"; done

[ -n "$VM" ] || fail "no VM named: put VM=<tart vm> in $CONFIG (see --help)"
for tool in tart sshpass; do command -v "$tool" >/dev/null || fail "$tool is missing: brew install $([ "$tool" = tart ] && echo cirruslabs/cli/tart || echo sshpass)"; done
[ -n "$SETUP_ROM" ] || command -v cwebp >/dev/null || fail "cwebp is missing: brew install webp"
tart list 2>/dev/null | awk -v vm="$VM" '$2 == vm && $NF == "running" { found = 1 } END { exit !found }' || fail "the VM '$VM' isn't running"

# One run at a time on the VM's screen.
if [ -n "$VM_LOCK" ] && [ -z "${CODEBEIGE_SHOTS_LOCKED:-}" ]; then
  info "Waiting for the lock on $VM ($VM_LOCK)…"
  exec env CODEBEIGE_SHOTS_LOCKED=1 lockf -t 3600 "$VM_LOCK" bash "$0" ${ARGS[@]+"${ARGS[@]}"}
fi

# One shared SSH connection, by password (agent keys offered first would use up the VM's tries).
SOCKET="/tmp/codebeige-shots-ssh-$VM.sock"
ssh_options() {
  echo -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10 \
    -o PubkeyAuthentication=no -o PreferredAuthentications=password -o NumberOfPasswordPrompts=1 \
    -o ControlMaster=auto -o "ControlPath=$SOCKET" -o ControlPersist=600
}
vm() { sshpass -p "$VM_PASSWORD" ssh $(ssh_options) "$VM_USER@$VM_IP" "$@"; }
vm_copy() { sshpass -p "$VM_PASSWORD" scp $(ssh_options) -q "$@"; }
vm_disconnect() { ssh $(ssh_options) -O exit "$VM_USER@${VM_IP:-none}" 2>/dev/null || true; }

# Until the VM answers SSH with its user's desktop up (the Dock running).
vm_connect() {
  local deadline=$((SECONDS + 300))
  while [ $SECONDS -lt $deadline ]; do
    VM_IP="$(tart ip "$VM" 2>/dev/null || true)"
    if [ -n "$VM_IP" ] && vm 'pgrep -xq Dock' </dev/null 2>/dev/null; then return 0; fi
    sleep 3
  done
  fail "the VM '$VM' didn't come up with a desktop within five minutes"
}

vm_display() { tart get "$VM" --format json | python3 -c 'import json, sys; print(json.load(sys.stdin)["Display"])'; }

# Stops the VM and waits for it to be back: by itself (launchd), or started here.
vm_restart() {
  vm_disconnect
  tart stop "$VM" >/dev/null 2>&1 || true
  local waited=0
  until tart list 2>/dev/null | awk -v vm="$VM" '$2 == vm && $NF == "running" { found = 1 } END { exit !found }'; do
    sleep 2; waited=$((waited + 2))
    if [ $waited -eq 30 ]; then
      info "$VM didn't restart by itself; starting it"
      nohup tart run "$VM" --no-graphics >/dev/null 2>&1 &
    fi
    [ $waited -lt 120 ] || fail "the VM '$VM' didn't start again"
  done
  vm_connect
  [ -z "$VM_PAUSE" ] || vm "$VM_PAUSE" </dev/null >/dev/null 2>&1 || true
}

ORIGINAL_DISPLAY=""
restore() {
  local status=$?
  trap - EXIT INT TERM
  if [ -n "$ORIGINAL_DISPLAY" ] && [ "$(vm_display)" != "$ORIGINAL_DISPLAY" ]; then
    info "Giving $VM its $ORIGINAL_DISPLAY display back (a restart)…"
    vm 'pkill -f "Code Beige.app/Contents/MacOS/Code Beige"; pkill -x BasiliskII; pkill -x backdrop' </dev/null >/dev/null 2>&1 || true
    tart set "$VM" --display "$ORIGINAL_DISPLAY"
    vm_restart || true
  fi
  [ -z "$VM_RESUME" ] || vm "$VM_RESUME" </dev/null >/dev/null 2>&1 || true
  vm_disconnect
  exit $status
}

vm_connect
if [ -n "$VM_PAUSE" ]; then
  info "Pausing what else uses $VM…"
  vm "$VM_PAUSE" </dev/null || fail "VM_PAUSE failed in $VM"
fi
trap restore EXIT
trap 'exit 130' INT TERM
vm "mkdir -p $WORK"

# ── Workspace Setup ──────────────────────────────────────────────────────────────────────────────
get_app() {
  vm "rm -rf $WORK/app && mkdir -p $WORK/app"
  if [ -n "$APP" ]; then
    info "Copying $(basename "$APP") into $VM…"
    ditto -c -k --keepParent "$APP" "$TMP/codebeige-shots-app.zip"
    vm_copy "$TMP/codebeige-shots-app.zip" "$VM_USER@$VM_IP:$WORK/app/app.zip"
    rm -f "$TMP/codebeige-shots-app.zip"
  else
    local path=/download; [ "$RELEASE" = beta ] && path=/download/beta
    info "Downloading the newest $([ "$RELEASE" = beta ] && echo release || echo stable release) from $SITE…"
    # Retried: just after a restart the VM answers SSH a few seconds before it can reach the internet.
    vm "curl -fsSL --retry 10 --retry-delay 3 --retry-all-errors -o $WORK/app/app.zip '$SITE$path'" || fail "couldn't download $SITE$path in the VM"
  fi
  vm "cd $WORK/app && ditto -x -k app.zip . && rm app.zip && test -d 'Code Beige.app'" || fail "the download isn't a Code Beige.app"
  info "$(vm "plutil -extract CFBundleShortVersionString raw '$WORK/app/Code Beige.app/Contents/Info.plist'; plutil -extract CFBundleVersion raw '$WORK/app/Code Beige.app/Contents/Info.plist'; plutil -extract GitCommitSHA raw '$WORK/app/Code Beige.app/Contents/Info.plist'" | paste -sd' ' - | awk '{ print "Code Beige " $1 " (" $2 "), commit " $3 }')"
}

if [ -n "$SETUP_ROM" ]; then
  get_app
  info "Copying the ROM and the startup disk into $VM…"
  vm "mkdir -p $WORK/inputs"
  vm_copy "$SETUP_ROM" "$VM_USER@$VM_IP:$WORK/inputs/mac.rom"
  vm_copy "$SETUP_DISK" "$VM_USER@$VM_IP:$WORK/inputs/system.dsk"
  info "Running Workspace Setup in $VM (its log: $WORK/setup.log)…"
  # The setup bundle is in the app. Its last step, launching its own sample by typing at the
  # Finder, needs a tidy desktop and isn't what the screenshots use, so a failure there is fine.
  vm "PATH=/opt/homebrew/bin:/opt/homebrew/sbin:\$PATH bash '$WORK/app/Code Beige.app/Contents/Resources/AgentSetup/setup.sh' \
        --rom $WORK/inputs/mac.rom --disk $WORK/inputs/system.dsk --headless > $WORK/setup.log 2>&1; tail -3 $WORK/setup.log" || true
  if [ -e "$HOME/.codebeige/shared/Beige Link" ]; then
    # Beige Link lives on the emulator's shared volume, with its code in a resource fork: tar keeps it.
    tar -C "$HOME/.codebeige/shared" -cf - "Beige Link" | vm 'mkdir -p ~/.codebeige/shared && tar -C ~/.codebeige/shared -xf -'
  fi
  vm 'test -f ~/.codebeige/environment.json' || fail "Workspace Setup didn't get as far as a toolchain: see $WORK/setup.log in the VM"
  # Setup records the emulator only once its sample check passes. When the emulator and the machine
  # are there without it, record them the way setup would, so Run has its ROM and disk. And the
  # machine gets the 640 × 480 screen the sample is shown on.
  vm 'python3 - && sed -i "" "s|^screen .*|screen win/640/480|" ~/.codebeige/machine/prefs' <<'EOF'
import glob, json, os, pathlib
root = pathlib.Path.home() / '.codebeige'
path = root / 'environment.json'
manifest = json.loads(path.read_text())
unix = glob.glob(str(root / 'sources/macemu-*/BasiliskII/src/Unix'))
machine = root / 'machine'
if manifest.get('emulator'):
    print('  The emulator is set up.')
elif unix and all((machine / name).exists() for name in ('rom', 'system.dsk', 'prefs')):
    manifest['emulator'] = {
        'executable': unix[0] + '/BasiliskII', 'launchScript': unix[0] + '/launch_app.py', 'pythonExecutable': '/usr/bin/python3',
        'preferencesFile': str(machine / 'prefs'), 'romFile': str(machine / 'rom'), 'systemDisk': str(machine / 'system.dsk'),
        'sharedDirectory': str(root / 'shared')}
    temporary = path.with_suffix('.json.new')
    temporary.write_text(json.dumps(manifest, indent=2, sort_keys=True) + '\n')
    os.replace(temporary, path)
    print("  Setup's sample check didn't pass; recorded the emulator it built anyway.")
else:
    raise SystemExit("  ✗ no emulator was built: see the VM's ~/.codebeige/report.json")
EOF
  info "Workspace Setup is in $VM's ~/.codebeige."
  exit 0
fi

# ── The screenshots ──────────────────────────────────────────────────────────────────────────────
scenes="${SCENES:-designer,inspector,preview,emulator,graphql,icons,samples}"
case ",$scenes," in *,preview,*|*,emulator,*)
  vm 'test -f ~/.codebeige/environment.json' || fail "$VM has no Workspace Setup, which the preview and emulator scenes need: run $0 --setup ROM DISK first, or leave them out with --scenes"
esac

ORIGINAL_DISPLAY="$(vm_display)"
if [ "$ORIGINAL_DISPLAY" != "$VM_DISPLAY" ]; then
  info "Giving $VM a $VM_DISPLAY display for the run (a restart)…"
  tart set "$VM" --display "$VM_DISPLAY"
  vm_restart
  vm "mkdir -p $WORK"
fi

# The display's 2× mode at its own size: a restart can come back in a 1× mode someone chose before.
cat > "$TMP/codebeige-shots-retina.swift" <<'EOF'
import CoreGraphics
let display = CGMainDisplayID()
let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
let modes = (CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode]) ?? []
let retina = modes.filter { $0.pixelWidth == 2 * $0.width && $0.isUsableForDesktopGUI() }
// The width asked for, in points; else the widest (which may be scaled down to the display).
let wanted = CommandLine.arguments.count > 1 ? Int(CommandLine.arguments[1]) : nil
guard let best = retina.first(where: { $0.width == wanted }) ?? retina.max(by: { $0.width < $1.width }) else {
  print("no 2× mode: this display has none")
  exit(1)
}
if let current = CGDisplayCopyDisplayMode(display), current.width != best.width || current.pixelWidth != best.pixelWidth {
  var config: CGDisplayConfigRef?
  CGBeginDisplayConfiguration(&config)
  CGConfigureDisplayWithDisplayMode(config, display, best, nil)
  // For this login only: the VM's own choice of mode is back after its restart.
  guard CGCompleteDisplayConfiguration(config, .forSession) == .success else {
    print("couldn't switch to \(best.width)×\(best.height) at 2×")
    exit(1)
  }
}
print("\(best.width)×\(best.height) points at 2×")
EOF
xcrun swiftc -O -target arm64-apple-macos14.0 "$TMP/codebeige-shots-retina.swift" -o "$TMP/codebeige-shots-retina" 2>/dev/null \
  || fail "couldn't build the display helper (is Xcode's command line installed?)"
vm_copy "$TMP/codebeige-shots-retina" "$VM_USER@$VM_IP:$WORK/retina"
rm -f "$TMP/codebeige-shots-retina" "$TMP/codebeige-shots-retina.swift"
info "Display: $(vm "$WORK/retina ${VM_DISPLAY%%x*}" || true)"

# The plain desktop the windows are captured over (see screenshots.py), built here like the helper above.
xcrun swiftc -O -target arm64-apple-macos14.0 "$REPO/scripts/screenshots-backdrop.swift" -o "$TMP/codebeige-shots-backdrop" 2>/dev/null \
  || fail "couldn't build scripts/screenshots-backdrop.swift"
vm_copy "$TMP/codebeige-shots-backdrop" "$VM_USER@$VM_IP:$WORK/backdrop"
rm -f "$TMP/codebeige-shots-backdrop"

get_app
vm_copy "$REPO/scripts/screenshots.py" "$VM_USER@$VM_IP:$WORK/screenshots.py"
vm "rm -rf $WORK/png && mkdir -p $WORK/png; pkill -x BasiliskII; pkill -x backdrop; true"
info "Taking the screenshots in $VM…"
vm "cd $WORK && PATH=/opt/homebrew/bin:\$PATH python3 screenshots.py --app '$WORK/app/Code Beige.app' --png $WORK/png \
      --backdrop $WORK/backdrop --scenes '$scenes' ${APPEARANCES:+--appearances '$APPEARANCES'}; result=\$?; pkill -x BasiliskII; pkill -x backdrop; exit \$result" \
  || fail "the screenshots failed in $VM"

PNGS="$(mktemp -d "$TMP/codebeige-shots-png.XXXXXX")"
vm "tar -C $WORK/png -cf - ." | tar -C "$PNGS" -xf -
if [ -n "$KEEP" ]; then mkdir -p "$KEEP" && cp "$PNGS"/*.png "$KEEP"/ && info "The captures are in $KEEP"; fi
info "Encoding into Services/Web/site/img…"
python3 "$REPO/scripts/screenshots.py" --encode "$PNGS"
rm -rf "$PNGS"
