# Classic Mac runtime (Code Beige)

The runtime + build toolchain that turns a Code Beige `.beige` document into a runnable
Classic Macintosh (68k) application, built with the [Retro68](https://github.com/autc04/Retro68)
toolchain and run in the [BasiliskII](https://github.com/mathieutozer/macemu) emulator.

## Structure

- `Tools/classicui2rez.swift` — converts a `.beige` JSON document to Rez source (`.r`)
  containing `MBAR`, `MENU`, `CUIw`, and `CUIv` resources. Runs at CMake build time.
- `Apps/ClassicUI/` — the C++ runtime. `ResourceView` loads the `CUIv` view tree at
  runtime and builds a ClassicUI view hierarchy; layout is via Yoga flexbox.
- `Apps/yoga/` — vendored Facebook Yoga flexbox engine (MIT — see `../THIRD-PARTY.md`).
- `Apps/ComposableArchitecture/` — a C++ port of Point-Free's The Composable
  Architecture (see `../THIRD-PARTY.md`).
- `Apps/BeigeDemo/` — worked example: loads menus + a window UI from Code Beige-generated
  resources. Start here.
- `bin/retro68.sh` — build/run/deploy wrapper around CMake + Retro68 + BasiliskII.
- `bin/analyze-68k-binary.py` — optional post-build structural analysis of the `.bin`.

## Building the demo

Install the toolchain first (see [retro68-setup](https://github.com/mathieutozer/retro68-setup)),
then:

```bash
cd Classic
bin/retro68.sh build Apps/BeigeDemo          # configure + make
bin/retro68.sh run   Apps/BeigeDemo          # build, then launch in BasiliskII
```

`retro68.sh` expects the toolchain at `~/.retro68/Retro68-build/...` and BasiliskII per
the `RETRO68_*` environment variables documented at the top of the script. Running needs
a Mac ROM + System disk image, which you supply yourself (Apple's, not distributed here).

## Pipeline

1. `.beige` JSON (designed in Code Beige.app)
2. `classicui2rez.swift` → `.r` Rez source (at CMake build time)
3. Rez compiles to a resource fork
4. `ClassicUI/ResourceView` loads the `CUIv` resources and builds the view tree at runtime

## Gotchas (68k)

- **`std::vector` brace-init as a struct default member** hangs on launch — initialize
  vectors explicitly in code instead.
- **Don't link OpenTransport** (`OpenTransport*`, `ToolLibs.far`) unless networking is
  actually used — static init hangs the cooperative scheduler.
- **Avoid heavy C++ template machinery** (e.g. many `std::map<std::string,
  std::function<...>>` members) — too much code for 68k; wire views to state with simple
  helper functions instead.
