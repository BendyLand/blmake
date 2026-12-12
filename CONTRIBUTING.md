# Contributing to blmake

Thanks for your interest in contributing to `blmake`!

`blmake` combines a lightweight C host and embedded Lua 5.3 VM with declarative `blmake.lua` and `cmake-bns.toml` / `blmake.toml` front-ends, a zero-clutter direct/incremental C/C++ compiler, a `CMakeLists.txt` / `premake5.lua` exporter, deep `#include` and build-file analyzers, and Premake 5's native build-system backends (`gmake`, `ninja`, `vs2022`, `xcode4`, `codelite`, `compilecommands`).

---

## Repository Architecture

- **`src/host/`** — Native C host layer (CLI bootstrap, filesystem/path/process primitives, 64-bit FNV-1a file hashing in `os_hashfile.c`, `os_setenv.c`, embedded script loader).
- **`src/base/`** — Core Lua runtime utilities, TOML/JSON parsers, option/action registries, and Premake configuration baking engine ("the oven").
- **`src/actions/blmake/`** — Declarative `blmake.lua` loader & bidirectional state translator (`blmake_schema.lua`), direct & `.blmake/` incremental compiler (`blmake_direct.lua`), modern `CMakeLists.txt` generator (`blmake_cmake.lua`), and unified CLI subcommands (`_blmake.lua`).
- **`src/actions/init/`** — Existing build-system importer (`init_buildscan.lua`), recursive `#include` scanner (`init_scanner.lua`), staged `$EDITOR` TOML wizard (`init_steps.lua`, `_init.lua`), interactive menu editor (`init_edit.lua`), and Premake Lua emitter (`init_emit.lua`).
- **`modules/`** — Native build-system backends (`gmake`, `ninja`, `vstudio`, `xcode`, `codelite`, `compilecommands`, `self-test`).
- **`tests/`** — Automated unit and integration test suites (including `tests/base/test_blmake.lua` and `tests/base/test_init_wizard.lua`).

---

## Development Workflow

1. **Bootstrap once:**
   ```bash
   make
   ```
2. **Iterate rapidly on Lua scripts without recompiling** using `--scripts=.`:
   ```bash
   ./bin/release/blmake --scripts=. <subcommand>
   ```
3. **Register any new built-in Lua script** in `src/_manifest.lua` (or the relevant module's `_manifest.lua`) so it is compiled into `src/scripts.c` during release builds.
4. **Rebuild the standalone embedded binary** (automatically re-embeds `src/scripts.c`):
   ```bash
   ./blmake build
   # or: make
   ```
5. **Run the automated test suite** before committing:
   ```bash
   make test
   # or run a specific suite:
   ./blmake --file=cmake-bns.lua --scripts=. --test-only=base_blmake test
   ```

---

## Coding Conventions

- Match the surrounding file's formatting and `.editorconfig` settings (tabs for indentation in C and Premake Lua modules, Unix `LF` line endings).
- Note that `scripts/embed.lua` strips Lua comments when embedding scripts into `src/scripts.c`—avoid placing literal `\n--` sequences inside multiline `[[ ... ]]` string literals in embedded Lua files (construct generated Lua comment lines via `table.insert(lines, "-- ...")` instead).
- Add unit tests in `tests/base/test_blmake.lua` (or the relevant backend module's `tests/` folder) for new features and bug fixes.
