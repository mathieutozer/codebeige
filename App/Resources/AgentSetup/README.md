# Code Beige agent setup

This bundle installs a pinned Retro68 toolchain with open Multiversal interfaces,
builds `mathieutozer/macemu`, compiles the bundled ClassicUI sample, and launches
it in an isolated BasiliskII machine. It reports success only after the sample's
event loop writes two advancing heartbeats with a new build-specific nonce.
Then it builds Beige Link into the shared folder (the Unix volume), opens it once
and sets it to open at every startup, so Code Beige's Run sends apps through it.
Setup passes without Beige Link (report steps `link-build` and `beige-link`), and
Run types at the Finder until it's set up from Devices › Code Beige Emulator.

Give `AGENT-PROMPT.txt` and the bundle to an agent with terminal access to your Mac.
The installer needs Apple Command Line Tools, Homebrew, network access, and a
32-bit-clean Macintosh ROM (512 KB or 1 MB) plus a bootable System 7/8 disk you supply. Missing brew packages
are installed automatically. The agent handles installing Homebrew and prompting
you to complete any macOS prerequisite dialogs. Intel is an intended target;
validation status is recorded separately from the recipe. On 2026-10-27, the
source bootstrap and complete sample launch passed on an Apple Silicon Studio
using headless SDL. The screenshot was inspected and the live sample heartbeat
advanced across repeated runs. Intel and opening a host window are not yet tested.

```bash
cd /path/to/codebeige-agent-setup
shasum -a 256 -c SHA256SUMS
bash setup.sh --rom /path/to/Mac.ROM --disk /path/to/system.dsk
```

No disk that starts up? Give an install CD or floppy image instead:
`--installer /path/to/install.iso --disk-size 500`. Setup makes a blank, 500 MB
HFS Macintosh HD (hfs.py), opens the emulator starting up from the installer, and
waits while you install the System and shut down; it carries on once Macintosh HD
has a System Folder. `python3 automation.py screenshot ROOT screen.png` captures
the emulator's screen meanwhile. With no ROM or disk at all, setup prepares
everything except the emulator and passes with `"emulatorSkipped": true`.

All setup state lives in `~/.codebeige` by default. Use `--root /another/path` to
isolate a different installation. The upstream Retro68 build requires this root
to have no whitespace. `--jobs 4` limits build parallelism. Allow substantial
disk space and time for the compiler build. `--headless` uses SDL's dummy display
and closes only the newly launched emulator after verification.

The ROM and disk are copied into `machine/`; originals and global BasiliskII
preferences are untouched. The installer never kills an existing emulator.
The bundled `macemu-isolation.patch` exposes the fork's existing machine-directory
support as `--vmdir`, so PRAM also stays in this installation. It is applied only
to the installer-owned source checkout and included in the build receipt hash.
The patch also reports framebuffer byte order to the capture client, keeping
screenshots correct with both the headless and windowed SDL display layouts.
Close the setup emulator before running setup again. Rerunning uses built tools
and incremental sample builds, but creates a fresh launch nonce each time.
`sample/` is an installer-owned smoke fixture; copy it elsewhere before editing.

The important outputs are `report.json`, `sample-running.png`, `environment.json`,
`sample/`, and `logs/`. An incomplete run leaves a diagnostic report. The
environment manifest configures Code Beige's Build/Preview/Run actions for SDK
projects. It is not evidence of a successful launch by itself.

For SDK development, add `--sdk /path/to/classic-sdk`. CMake compiles directly
from that checkout, so SDK edits appear on the next build. Setup will not edit
it. The default SDK is a checksummed source snapshot in `sdks/`; edits there are
detected and refused. `--toolchain /path/to/toolchain` is an explicit development
override, recorded in the report; omit it when validating the source bootstrap.

Retro68 and macemu source revisions are pinned in `profile.json`. Homebrew
dependencies use available package versions. The SDK archive and per-file hashes
record the exact bundled snapshot, including changes after the extraction
baseline. Source licenses remain in their directories. Code Beige's existing
ChicagoFLF font resource is included for the native-preview manifest.

## Build a bundle from the repositories

From the Code Beige checkout, with the `ClassicSDK` submodule checked out
(`git submodule update --init ClassicSDK`):

```bash
python3 setup/build-bundle.py --sdk ClassicSDK \
  --output /absolute/new/path/codebeige-agent-setup
python3 -m unittest discover -s setup/tests -v
```

The SDK checkout must be clean: the bundle records its repository and commit as
provenance. The output directory must be new. The builder creates that directory and an
adjacent `.tar.gz`. No public release is assumed or published. Preserve the
extracted bundle at a stable path because the manifest references its font.

## Swift app integration and fresh-VM testing

Code Beige now opens Workspace Setup on first launch. It can also be reopened from
**Code Beige → Workspace Setup…**. All setup surfaces, including title bar and sidebar,
are opaque and use shared DesignSystem/InspectorKit components.

The app exports its bundled installer to a versioned folder under
`~/Library/Application Support/Code Beige/AgentSetup/`. The copied prompt contains
that actual path, the installation root, and selected SDK/ROM/disk paths. No
unpublished release URL is needed. Choose an existing installation to adopt a
non-default root. The default manifest is `~/.codebeige/environment.json`.

On a fresh Tart macOS 26+ VM:

1. Copy the built Code Beige.app to the VM and launch it.
2. Choose **Set up with agent**, copy the prompt, and paste it into a local agent.
3. Complete any Apple developer-tools/Homebrew interaction requested by the agent.
4. Supply your compatible ROM and bootable disk. The installer copies both and
   creates `machine/prefs` with complete emulator settings. No existing BasiliskII
   installation or `~/.basilisk_ii_prefs` is required.
5. Keep Code Beige open: it polls the report while your agent works. Native preview
   is verified separately by loading, rendering, sending input, and resizing.
6. Open the sample when all checks pass. Build/Run use the manifest's explicit
   tool locations; the native preview uses the selected SDK checkout.

A saved manifest alone never unlocks Ready. Ready requires the current manifest
hash, all required files, a passing native-preview step, and recorded advancing
sample heartbeats with a screenshot. It describes the last verified run, not a
claim that the emulator remains open. The managed profile supports 68k +
BasiliskII; PPC and physical-Mac deployment are not part of this profile.

## Logs and diagnostics

Each installer attempt has a unique `runID`, `startedAt`, `updatedAt`, and
`logDirectory` in `report.json`. Nothing overwrites earlier attempts' logs.

- `~/.codebeige/logs/<runID>/events.jsonl`: UTC timestamps, step transitions,
  command arguments, exit codes, elapsed time, and launch proof events.
- The same folder contains full compiler/CMake/emulator output and macOS,
  Xcode/CLT, Homebrew and Swift version probes.
- `~/.codebeige/logs/editor-*.log`: subsequent editor Build/Run commands and output.
- `~/Library/Logs/Code Beige/workspace-setup.jsonl`: app-side setup actions, checks,
  failures, selections, diagnostics exports, and uninstall results. Rotates at 1 MiB.

Use **Setup help & details → Export diagnostics…** to save a ZIP. It includes
configuration paths, reports, receipts and up to 40 recent logs per category,
with the last 512 KiB of each file. It excludes ROMs, disk images, SDK source,
and the shell environment. The copied repair prompt also includes bounded tails
from the three most recent installer command logs. Full logs remain in the VM.

Export diagnostics **before** resetting: uninstall removes installer logs along
with the environment. App-side logs remain to record the removal result.

## Reset and uninstall

**Reset or uninstall…** previews the exact removal list before the destructive
button is available. Close the Code Beige emulator first. This removes the managed
SDK, source/build trees, sample (including edits), shared folder, private ROM/disk
copies (including guest changes), receipts and installer logs. A successful
removal returns to Welcome, ready for a new setup. The app remains installed.

The optional Homebrew removal only considers formulas recorded as newly installed
by setup. Packages needed by other installed formulas are preserved. Pre-existing
packages, Homebrew itself, and Apple's developer tools are never removed. Older
installations without dependency receipts cannot have their shared package
ownership inferred. External SDK checkouts and original ROM/disks are preserved;
a developer checkout inside a removal tree blocks removal until it is moved.
Unknown files in the installation root are listed as preserved.

CLI equivalent (review first):

```sh
python3 uninstall.py --root "$HOME/.codebeige"
python3 uninstall.py --root "$HOME/.codebeige" --confirm-root "$HOME/.codebeige"
# Optional: append --remove-dependencies to remove recorded, unshared formulas.
```

For a completely pristine OS baseline, use a fresh Tart VM/snapshot. Uninstall
intentionally does not remove shared system prerequisites or the Code Beige app.

## Updating the embedded bundle

`App/Resources/AgentSetup/` is a generated, checksummed release input. After editing
installer code or bumping the `ClassicSDK` submodule, run
`bash scripts/package-setup.sh` (or pass another clean SDK checkout as its argument).
If the sample document changes, first regenerate its preview data with
`bash scripts/generate-sample-resources.sh`. Commit the regenerated bundle with
its source changes, then regenerate the Tuist project and build. Release builds
must retain the existing library-validation entitlement for native previews.

### Update only the managed SDK

After installing a newer Code Beige build, `python3 setup.py --update-sdk` installs
its checksum-verified SDK snapshot and updates the existing environment manifest.
It preserves the compiler, emulator preferences, ROM, disk, and projects. The
previous manifest is recorded in the update's log directory. Developer checkouts
are refused rather than overwritten. A full setup now enables `ether slirp` for
Classic HTTP clients; existing emulator sessions must be restarted after a
networking preference change. Code Beige's bundled Star Wars sample documents this
and uses the built-in HTTP-to-HTTPS proxy, without ngrok.
