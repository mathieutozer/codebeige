# Third-Party Notices

Code Beige itself is MIT licensed (see [LICENSE](LICENSE)). It bundles and builds on the
following third-party work.

## Yoga

`Classic/Apps/yoga/` is Facebook's [Yoga](https://github.com/facebook/yoga) flexbox
layout engine, vendored and configured for the 68k/PPC toolchain. Yoga is **MIT
licensed**; its license is preserved at `Classic/Apps/yoga/LICENSE`.

## The Composable Architecture (C++ port)

`Classic/Apps/ComposableArchitecture/` is a C++ port of Point-Free's
[The Composable Architecture](https://github.com/pointfreeco/swift-composable-architecture),
itself inspired by the [Elm Architecture](https://guide.elm-lang.org/architecture/)
(Evan Czaplicki). The port is an independent reimplementation in C++; the name and the
architecture are credited to Point-Free (Brandon Williams & Stephen Celis). Used with
their blessing.

## Swift packages

[The Composable Architecture](https://github.com/pointfreeco/swift-composable-architecture) and
[swift-snapshot-testing](https://github.com/pointfreeco/swift-snapshot-testing), both by Point-Free
(**MIT**), plus [Yoga](https://github.com/facebook/yoga) (**MIT**), are resolved by Swift Package
Manager, not vendored. So are Code Beige's own packages,
[swift-design-system](https://github.com/mathieutozer/swift-design-system),
[swift-inspector-kit](https://github.com/mathieutozer/swift-inspector-kit) and
[swift-omnibox](https://github.com/mathieutozer/swift-omnibox) (all **MIT**).

## Fonts

- **ChicagoFLF** (`ClassicRendering/Resources/ChicagoFLF.ttf`, also in the embedded setup bundle)
  is a bitmap-style font that Robin Casady released into the **public domain**, as its own
  embedded notice says. It imitates the look of the Mac's Chicago face; it is not Apple's font.
  Apple's fonts are never shipped (`scripts/extract-mac-fonts.py` keeps them on your machine).
- **Ahem** (`Classic/Apps/yoga/gentest/fonts/Ahem.ttf`) is the test font distributed with Yoga's
  layout tests.

## Classic SDK snapshot

The app embeds a snapshot of the [Classic SDK](https://github.com/mathieutozer/classic-sdk)
(**MIT**, a separate repository) in `App/Resources/AgentSetup/`. That snapshot carries its own
license files, including Google's **Noto Emoji** under the **SIL Open Font License 1.1**
(`Apps/Emoji/LICENSE`).

## CRT display shader

`Package/BeigeKit/Sources/BeigeKit/Shaders/CRT.metal` uses Gaussian beam
reconstruction inspired by Timothy Lottes' public-domain
[CRT shader](https://github.com/libretro/slang-shaders/blob/master/crt/shaders/crt-lottes.slang).
Code Beige's Metal implementation uses a neutral phosphor profile, output-pixel
footprint filtering, and explicit linear-light blending.

## Source editor

The C/C++ source editor is [CodeEditSourceEditor](https://github.com/CodeEditApp/CodeEditSourceEditor)
with CodeEditTextView (both **MIT**), TextFormation (**BSD-3-Clause**), and the
tree-sitter grammars packaged by [CodeEditLanguages](https://github.com/CodeEditApp/CodeEditLanguages).
CodeEditLanguages and CodeEditSymbols ship without a license file; the grammars
they wrap are individually MIT licensed. Completion comes from the clangd that
ships with Xcode, run as a separate process.

## Toolchain (not distributed here)

Code Beige's runtime is built and run with external tools that are **not** included in this
repository:

- [Retro68](https://github.com/autc04/Retro68) — GCC-based 68k/PPC cross-compiler.
  GPLv3, with the GCC Runtime Library Exception (so programs built with it are not
  themselves GPL-encumbered).
- [BasiliskII](https://github.com/mathieutozer/macemu) — a fork of the macemu
  BasiliskII emulator. GPLv2.

## Apple intellectual property (you must supply your own)

Running a built application in the emulator requires a **Macintosh ROM** and **Mac OS /
System software**, both of which are Apple's copyrighted property. They are not, and
cannot be, distributed here — you must obtain them yourself. Likewise, Apple's
**Universal Interfaces / MPW** (an optional alternative to Retro68's open Multiversal
interfaces) are Apple's and are not included.
