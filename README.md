# Code Beige

A macOS visual resource editor for designing **Classic Mac (System 7-era)** apps —
menus, windows and view hierarchies — that compiles your design to Rez resources
(`MBAR`, `MENU`, `SIZE` and a custom `CUIv` view resource) and runs it on a real 68k
Mac in an emulator. Documents are JSON files with the `.beige` extension.

## From a design to a running Classic app

The macOS app designs, builds and runs. A `.beige` document becomes a real 68k
Macintosh application through the [Classic SDK](https://github.com/mathieutozer/classic-sdk)
(the `ClassicSDK/` submodule) plus two external pieces:

```
   ┌─ design in Code Beige.app ───────────┐
   │  Foo.beige  (JSON)                    │
   └───────────────────────────────────────┘
                   │  ClassicSDK/Tools/classicui2rez.swift  (at CMake build time)
                   ▼
   Foo.r  (Rez: MBAR / MENU / CUIw / CUIv)
                   │  Retro68 toolchain  (Rez → resource fork, C++ → 68k)
                   ▼
   Foo.APPL  ──────┤  ClassicUI loads the CUIv view tree at runtime
                   ▼
   run in BasiliskII (the macemu fork, with automation)
```

- **`ClassicSDK/`** — the runtime that makes a design runnable: the `classicui2rez`
  converter, the **ClassicUI** C++ view framework (Yoga-based layout and a C++ port
  of The Composable Architecture), optional networking and GraphQL libraries, and
  **Beige Link**, the small app that lets Code Beige run builds on a real old Mac.
  The sample apps in [`Samples/`](Samples/) show it in use.
- **Retro68** — the m68k/PPC cross-compiler.
- **macemu** — the [BasiliskII fork](https://github.com/mathieutozer/macemu), built
  from source for its automation patches.

You supply your own Mac ROM and System software. They belong to Apple and are
**not** distributed here.

## Requirements

- **macOS 26+** (the UI relies on APIs not available on earlier systems).
- **Apple silicon** for the released app. Building from source on one of the few Intel Macs
  that run macOS 26 may work, but isn't tested.
- [mise](https://mise.jdx.dev), which pins the Tuist version (4.186.1).
- Xcode with Swift 6.

Swift package dependencies are resolved automatically:
[swift-design-system](https://github.com/mathieutozer/swift-design-system),
[swift-inspector-kit](https://github.com/mathieutozer/swift-inspector-kit),
[swift-omnibox](https://github.com/mathieutozer/swift-omnibox),
[The Composable Architecture](https://github.com/pointfreeco/swift-composable-architecture),
[swift-snapshot-testing](https://github.com/pointfreeco/swift-snapshot-testing) and
[Yoga](https://github.com/facebook/yoga).

## Building the app

```bash
git clone --recurse-submodules https://github.com/mathieutozer/codebeige.git
cd codebeige
mise install
make open       # resolve dependencies, generate CodeBeige.xcworkspace and open Xcode
```

In an existing clone, run `git submodule update --init` to fetch the SDK.

`make build` generates and builds from the command line instead, and
`make generate` only regenerates.

Use `make open` (or `./scripts/generate.sh`) rather than a plain `tuist generate`.
It refreshes Tuist's dependency metadata, including local packages, and raises older
dependency deployment targets to macOS 12 for Xcode 27 compatibility.

## Repository layout

| Path | What it is |
| --- | --- |
| `App/` | The macOS app target and first-launch setup. |
| `Package/BeigeKit/` | Editors, models, Classic rendering, Rez/C++ generation, the GraphQL editor and the MCP server. |
| `Package/BeigeEnvironment/` | The machine configuration model, the app's names and folders (`BeigeBrand`), and `codebeige-setup doctor`. |
| `ClassicSDK/` | The [Classic SDK](https://github.com/mathieutozer/classic-sdk) (submodule) that projects build against. |
| `Classic/` | The older in-tree runtime and `BeigeDemo`, kept for legacy projects. |
| `Samples/` | The sample apps the Projects window offers (Star Wars, Gallery, Chat, Secure Fetch) and their catalog. |
| `Services/Web/` | The website at codebeige.mathieutozer.com, with its downloads, the update feed and supporter keys. |
| `setup/` | The agent setup bundle: installer, pinned toolchain recipe and sample. |
| `scripts/` | Generation, packaging and verification scripts. |

## Setting up the toolchain

Code Beige's first-launch onboarding walks through installing the toolchain. It hands an
agent the [setup prompt](setup/AGENT-PROMPT.txt) and checks progress independently.
The installer in [`setup/`](setup/README.md) builds Retro68 with the open
Multiversal interfaces and the macemu fork. It builds the sample, launches it in an
isolated BasiliskII machine and only reports success once the sample's event loop
writes two advancing heartbeats carrying a fresh build nonce. Everything lives in
`~/.codebeige` by default.

The app embeds this installer, with a snapshot of the `ClassicSDK` submodule, in
`App/Resources/AgentSetup/`. After changing the installer or bumping the
submodule, regenerate it with `bash scripts/package-setup.sh`. To build a
standalone bundle instead:

```bash
python3 setup/build-bundle.py --sdk ClassicSDK \
  --output /absolute/new/path/codebeige-agent-setup
```

Validation so far: Apple Silicon with a headless emulator. Intel and windowed launch
are not yet tested. See [setup/README.md](setup/README.md) for the full flow, logs,
diagnostics export and uninstall.

### Checking an environment

`Package/BeigeEnvironment` has no external dependencies. It provides the
machine configuration that the app reads for Build, Run and native Preview, plus a
read-only inventory command:

```bash
swift test --package-path Package/BeigeEnvironment
swift run --package-path Package/BeigeEnvironment codebeige-setup doctor \
  --manifest "/absolute/path/environment.json"
```

Without `--manifest`, it reads `~/.codebeige/environment.json`. Start from the
[example manifest](Package/BeigeEnvironment/Examples/environment.json) and
replace every path with a real absolute path.

`doctor` prints JSON and never launches anything or modifies the machine. It exits
0 when the inventory passes, 1 for missing prerequisites and 2 for invalid
arguments or configuration. Each capability is reported as `blocked` or
`unverified`: file presence never means ready. A missing emulator blocks Run but not
Build or Preview.

For SDK development, set `sdkRoot` to your checkout and `sdkMode` to
`localCheckout`. Only an explicit `managed` mode marks an SDK as installer-owned.

## The Classic SDK

New projects build against the [Classic SDK](https://github.com/mathieutozer/classic-sdk),
pinned here as the `ClassicSDK` submodule, through `CLASSIC_SDK_ROOT`.
Its CMake build provides `ClassicSDK::UI`, `classic_sdk_add_application` and
`classic_sdk_add_preview`. Native preview and Classic targets use separate
project-owned build directories and compile the SDK checkout directly, so no
installation step is needed. The default project template uses the open
Multiversal interfaces, and the SDK includes the Toolbox glue needed to link
without Apple's original interface libraries.

To generate a fresh project outside both source trees:

```bash
./scripts/generate-sdk-smoke.sh "/absolute/path/to/new/SDKSmoke"
```

## Emulator display

Open **Window → Devices & Emulators** (⇧⌘2), select an emulator and enable
**Display → CRT display** in its inspector. The setting is off by default, saved per
emulator, and applies immediately. It affects Code Beige's embedded display only, not
the emulator's resolution, input mapping or raw MCP screenshots.

The Metal effect reconstructs soft beams from the original pixel centres, blending
neighbouring pixels and overlapping scanlines in linear light with a small phosphor
glow and gentle edge shading. It keeps the image geometry flat and adds no flicker.
To render and check the shader in a GUI session with Metal:

```bash
./scripts/test-crt-display.sh /tmp/codebeige-crt-preview
# To test the compiled library shipped in an app:
CRT_SHADER_BUNDLE=/path/to/BeigeKit_BeigeKit.bundle \
  ./scripts/test-crt-display.sh /tmp/codebeige-crt-preview
```

## CI

There is no CI yet. The app needs a macOS 26 runner.

## Supporting Code Beige

Code Beige is free and open source, and everything in it works without paying. A **supporter
key** ($20, one time) backs development. Today it adds your name as a badge in the About window;
more extras may follow, and none of them will be features you need.

The check is ordinary open-source code (`Package/BeigeKit/Sources/BeigeKit/Supporter/`), so a
build you compile yourself can skip it, and debug builds turn the extras on for contributors.
That is intended. Buying a key is a way to say thanks, and the service that sells them is in
[`Services/Web/`](Services/Web/).

## License

MIT — see [LICENSE](LICENSE). Third-party components are listed in
[THIRD-PARTY.md](THIRD-PARTY.md).

## Transfers to slow Classic Macs

Beige Link 19 already supports companion-file installation. Code Beige now paces
68k uploads in 4 KiB pieces and uses the existing HELO/INFO exchange as an ordered
barrier before sending the next piece. Progress counts receiver-processed bytes,
rather than the modern machine's TCP queue. PPC retains its streaming path.
Both network sends and replies have bounded waits; cancelling Run closes the
connection so an incomplete transfer cannot hold subsequent operations indefinitely.
Late callbacks from an old connection cannot feed a replacement session.

MCP provides `device_transfer_status` for byte counts/phase without queueing behind
the upload, and `device_disconnect` to abort a stuck connection without restarting
the Mac. The next operation reconnects. These require the updated modern app;
pacing works with Link 19. Link 20 adds on-device CRC32 verification and caps
file-read replies at 4 KiB. Five local TCP regression tests cover uploads of both
forks, lost acknowledgements, cancellation/reconnect, bounded legacy read-back
and checksum capability negotiation (`LinkUploadTests` in `DeviceManagerTests.swift`). Real-hardware
results must be measured independently of these tests.

`device_files_checksum` returns a fork's byte count and CRC32. With Link 20 the
file stays on the Classic Mac; older Links fall back to small read-back requests.
The updater waits through the old copy's handoff before judging its version.

`device_startup` reads whether Beige Link opens at startup. Pass `enabled: true`
to create an alias to the running copy in Startup Items, or `false` to remove it.
The tool reads the setting back to verify it, and does not restart the Mac.
This uses the existing Link 10+ protocol; no Classic update is needed.

`device_launch` opens a named application already installed in Beige Builds,
without rebuilding or uploading it. Use `device_quit` before a fresh-process
measurement, and inspect the application after launch: its first frame may still
be rendering when the launch is acknowledged.

An ad-hoc-signed development rebuild may need Code Beige's Local Network permission
toggled off and back on in macOS System Settings. A denied network path is a
permission error and is reported before file transfer; it is not a slow Classic Mac.
