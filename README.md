# blmake

A straightforward Lua-configured build tool for C/C++!

## Building & Installing

Requires a C++20 compiler (`g++` or `clang++`) and Lua development headers (`liblua5.4-dev` / `liblua5.3-dev` on Linux, or `brew install lua` on macOS).

```bash
make            # builds ./blmake
sudo make install  # optional: installs to /usr/local/bin
```

Once built, `blmake` can also build itself via its own `blmake.lua`.

## About

`blmake` is the third and final project in my series of build tools (`blrun` for quick compile-and-run projects, `blbld` for medium multi-file projects, and `blmake` for larger C/C++ projects that would normally warrant Make or CMake).

Rather than inventing a custom DSL, `blmake` uses a standard Lua file (`blmake.lua`) defining a `Build` table—so static configuration stays readable, and conditional build logic uses ordinary Lua.

## Usage

```text
blmake [build]                     Build project using blmake.lua
blmake rebuild (-B)                Force a full clean recompile
blmake run [-- args...]            Build and run the output executable
blmake clean                       Remove built binary and cached object files
blmake gen [type] [-f|--force]     Generate blmake.lua with auto-detected defaults
                                   Types: full (default), build, simple, tiny, test
blmake [gen] cmake                 Generate CMakeLists.txt from blmake.lua
blmake [gen] premake               Generate premake5.lua from blmake.lua
blmake [gen] compile_commands      Generate compile_commands.json (alias: compdb)
blmake align [file]                Align inline comments in blmake.lua
blmake watch                       Enable incremental builds (.blmake/)
blmake watch clean                 Reset incremental build cache
blmake watch off                   Disable incremental builds and remove .blmake/
blmake help (-h, --help)           Show help menu
```

### Highlights
- **Smart `gen` presets:** Running `blmake gen` (or `blmake gen simple`, `tiny`, `build`, `test`) inspects your project directory (`src/`, `include/`, `build/`, source extensions) and fills in working defaults automatically. All presets share the same `Build` schema so you can add fields freely as your project grows.
- **Zero-clutter incremental builds:** Run `blmake watch` once to opt into incremental builds. Object files and content hashes (covering sources, project headers, and compiler/linker flags) are stored inside `.blmake/` without cluttering `src/`.
- **Build file & LSP export:** Export a clean `CMakeLists.txt`, `premake5.lua`, or `compile_commands.json` (for `clangd` editor autocomplete) straight from `blmake.lua`.
