# Star Wars — a Code Beige sample

Browse the six SWAPI films, select a film to read who made it, when it came
out and what's in it, and read its opening crawl in the films' own yellow.
Choose Episode or Release order in the header, and use Reload / Command-R to
fetch again. File → Quit and Command-Q exit normally.

The design is in Code Beige's Classic.pen ("Design — Star Wars"): a Platinum
window header with the status, the order pop-up and Reload; two-line film rows;
fact rows; and the crawl drawn in a canvas with a Platinum scroll bar. The
layout lives in `Star Wars.beige`; `StarWarsBrowser.h` supplies the data and
draws the header strip and the crawl.

Code Beige's live preview runs this same `main.cpp`, fetching through Code Beige on
`127.0.0.1:7341`, so it shows the live films too.

Choose **File → New Star Wars Sample…** in Code Beige to get an editable copy.
Keep Code Beige open, then Build & Run with 68k / Emulator selected.

Code Beige contains the server; there is no ngrok process, account, API key, or
separate server to install. Its loopback HTTP listener forwards
`/starwars/graphql` to `https://swapi-graphql.netlify.app/graphql` over HTTPS.
Internet access and a TCP/IP stack (MacTCP or compatible) on the guest system disk are required. The Classic client uses
`http://10.0.2.2:7341/starwars/graphql`; with BasiliskII's `ether slirp` setting,
10.0.2.2 reaches the emulator host. The default port is 7341. If you change
Code Beige's MCP port, update `kEndpoint` in `main.cpp` as well.

Fresh Workspace Setup installations enable `ether slirp`. For an older
installation, close the emulator and add that line to its private `machine/prefs`
if it has no `ether` setting. Leave other machines' preferences alone.
To update an existing managed SDK without reinstalling dependencies or changing
ROMs/disks, run the bundled installer with `--update-sdk`:

```sh
python3 /path/to/Code Beige.app/Contents/Resources/AgentSetup/setup.py --update-sdk
```

Developer SDK checkouts are preserved; update that checkout to include the
`ClassicSDK::GraphQL` and `ClassicSDK::Networking` CMake targets instead.
The films come through Code Beige's GraphQL code generation: `graphql/AllFilms.query.graphql`
and `graphql/Film.fragment.graphql` become `StarWars::Operations::AllFilms` and
`StarWars::Film` in `Generated/`. `main.cpp` sends `AllFilms` through the SDK's
`AsyncGraphQLClient` (on a Thread Manager thread, so the window stays live while
it loads), and when `processCompletions` reports it done, `AllFilms::read` gives
the films back from the cache as `Film` structs: no JSON handling in the app.
Requests time out after 30 seconds (the networking default).

## Edit it with an agent

Connect to Code Beige's MCP at `http://127.0.0.1:7341/mcp`. A ready-made sample can
be copied with `create_sample_project(directory: "/path/to/parent")`.
To recreate the development workflow:

1. `create_project` creates the project and opens it.
2. `get_reference`, `get_project`, `update_view`, and `update_project` define its UI.
3. `sample_services` supplies the editor and emulator proxy addresses.
4. `graphql_configure` uses `editor_url`; `graphql_fetch_schema` saves introspection.
5. `graphql_execute` checks live data; `graphql_save_operation` saves `Film` and `AllFilms`.
6. `graphql_codegen` generates the C++ fragment types and query strings in the app.
7. `get_source_context` identifies SDK headers. Edit the C++ sources using file tools.
8. `build` and `run` compile and launch through Code Beige.

The UI is in `Star Wars.beige`. `StarWarsBrowser.h` populates those resource
views for both the Classic app and native preview. The preview explicitly uses
fixture titles; the Classic app fetches live data. GraphQL source lives in
`graphql/`. Regenerate `Generated/` through MCP after changing operations.
The generated source included here lets a copied sample build immediately.

## Logs

- Host proxy: `~/Library/Logs/Code Beige/sample-services.log` (status, bytes, timing;
  no query bodies or headers).
- Classic client: `~/.codebeige/shared/StarWars.log` (launch address, loaded film
  count, errors, quit).
- Build/run: `~/.codebeige/logs/editor-*.log` and MCP `get_build_log`.

This sample pairs a Film fragment, film-browser design, JSON/GraphQL support and
MacTCP networking with a Code Beige resource-driven UI and an embedded HTTPS proxy.
