# blmake

A single, dependency-free C/C++ build tool and multi-backend build-system generator.

`blmake` lets you configure C and C++ projects using a minimal Lua table (`blmake.lua`)—or a declarative TOML file—and handles everything from fast, zero-clutter direct and incremental compilation to generating native build systems (`CMakeLists.txt`, GNU `Makefile`s, Ninja, Visual Studio, Xcode, CodeLite, `premake5.lua`, and `compile_commands.json`), all from one standalone executable with Lua 5.3 embedded directly inside.

---

## Core Workflow

As a developer, you only specify the facts you actually know about your project—**source files or globs, include directories, library paths, linked libraries, and language standard**—without writing CMake boilerplate or imperative build-script DSLs:

```lua
-- blmake.lua
Build = {
    std          = "c++20",
    src_dir      = "src",
    files        = {"*.cpp"},
    include_dirs = {"include"},
    libs         = {"pthread", "m"},
    warnings     = {"all", "extra"},
    output       = "my_app",
}
```

From that single minimal file, `blmake` drives every stage of your project lifecycle:

1. **Zero-Clutter Direct & Incremental Compilation (`blmake build`, `blmake watch`, `blmake run`):**
   Compile and run immediately without cluttering your tree with generated Makefiles, or opt into 64-bit FNV-1a content-hashed incremental object caching in `.blmake/` via `blmake watch`.
2. **Native Multi-Config Build Systems & IDE Projects (`gmake`, `ninja`, `vs2022`, `xcode4`, `codelite`):**
   Generate multi-configuration (`Debug` / `Release`) GNU Makefiles, Ninja build files, Visual Studio solutions, or Xcode projects directly in memory from `blmake.lua` (via `blmake`'s built-in Premake 5 engine)—with zero intermediate files.
3. **Portable Build Config & LSP Export (`cmake`, `premake`, `toml`, `compdb`):**
   Export a modern `CMakeLists.txt` (single- or multi-target), a standalone `premake5.lua`, a self-documenting TOML config, or `compile_commands.json` for `clangd` editor autocomplete.
4. **Deep `#include` Graph & Existing Build Importer (`gen`, `init`, `edit`):**
   Drop into an unconfigured C/C++ folder—or an existing CMake, Makefile, Autotools, Meson, or Visual Studio `.vcxproj` project—and run `blmake gen simple` (or `blmake init` / `blmake edit`) to auto-detect targets, header roots, `#include`-inferred libraries, and language standards.

---

## Building & Installing

Requires only a standard C compiler (`gcc`, `clang`, or MSVC) and `make`. Lua 5.3 and all built-in scripts are embedded directly into the standalone `blmake` executable (no external `liblua-dev` dependency):

```bash
make                # Bootstraps bin/release/blmake (and ./blmake at repo root)
make test           # Runs the 2,960+ automated unit & integration tests
sudo make install   # Optional: installs blmake to /usr/local/bin
```

Once built, `blmake` can self-host and rebuild its own codebase (automatically re-embedding any modified Lua scripts into `src/scripts.c`):

```bash
./blmake build
```

*(On Windows without GNU Make, run `Bootstrap.bat` from a Visual Studio Developer Command Prompt; see [`BUILD.txt`](BUILD.txt) for platform-specific bootstrap details.)*

---

## CLI Reference

Running `blmake` with no arguments prints the help menu. All operations are invoked via explicit subcommands:

```text
Usage: blmake <subcommand> [options] [arguments]

# Help & Version
blmake [help] (-h, --help)         Show the help menu (default when invoked with no args)
blmake --version (-v)              Print blmake version

# Build, Run & Incremental Cache
blmake build                       Compile project (auto-detects active Ninja/Make/CMake/VS/Xcode build, or direct)
blmake rebuild (-B)                Force a full clean recompile using the active build system
blmake run [-- args...]            Compile (if needed) and run executable, forwarding args
blmake watch                       Enable content-hashed incremental builds (.blmake/)
blmake watch clean                 Reset incremental build cache (.blmake/)
blmake watch off                   Disable incremental builds and remove .blmake/
blmake clean                       Remove built binaries, .blmake/ cache, and generated build dirs

# Authoring & Updating Configs
blmake gen [tier] [-f|--force]     Generate blmake.lua with deep-scanned project defaults
                                   Tiers: full (default), build, simple, tiny, test
blmake align [file]                Align inline '--' comments in blmake.lua
blmake edit                        Interactive terminal menu editor (supports blmake.lua & TOML configs)
blmake init                        Guided $EDITOR staged TOML setup wizard
blmake init --blank                Write a blank self-documenting TOML configuration template
blmake init --import               Import existing CMake/Makefile/Meson/.vcxproj into TOML

# Exporting Portable Build Configs & LSP Database
blmake [gen] cmake                 Export modern CMakeLists.txt (single- or multi-target)
blmake [gen] premake               Export standalone upstream-compatible premake5.lua
blmake [gen] toml [file]           Export declarative TOML config (e.g. blmake toml blmake.toml)
blmake [gen] compdb (or clangd)    Generate compile_commands.json for clangd / LSP

# Generating Native Build Systems & IDE Projects
blmake gmake (or make)             Generate GNU Makefiles (build/Makefile, Debug & Release)
blmake ninja                       Generate Ninja build files (build/build.ninja)
blmake vs2022 (or vs)              Generate Visual Studio 2022 .sln & .vcxproj
blmake xcode4 (or xcode)           Generate macOS Xcode .xcodeproj
blmake codelite                    Generate CodeLite workspace & projects
```

### Common Options

| Option | Description |
| :--- | :--- |
| `--file=FILE` | Use a specific `blmake.lua`, `.toml`, or Premake `.lua` configuration file. |
| `--backend=ACTION` | Build or generate using a specific backend (`gmake`, `ninja`, `cmake`, `vs2022`, `xcode4`, `direct`). |
| `--mode=MODE` | Select configuration mode (`debug`, `release`, `relwithdebinfo`, `minsizerel`). |
| `--target=NAME` | Build or run a specific target in a multi-target project. |
| `--direct` | Force zero-clutter direct compilation even when generated Make/Ninja/CMake files exist. |
| `-f`, `--force` | Overwrite an existing configuration file during `gen`, `init`, or `toml` export. |
| `-B`, `--rebuild` | Force a clean full recompile during `build` or `run`. |
| `--editor=CMD` | Override `$VISUAL` / `$EDITOR` for `blmake init` and `blmake edit --open-editor`. |
| `--emit-lua` | Also emit a standalone Premake Lua script alongside a TOML config. |

---

## Configuration Guide

### 1. Single-Target `blmake.lua`

All `Build` fields are optional except `files` (or `sources`); omit anything you don't need:

```lua
Build = {
    compiler        = "g++",                -- "g++", "clang++", "gcc", "clang", "cosmocc", "emcc"
    std             = "c++20",              -- "c++17", "c++20", "c++23", "c11", "c17", "gnu++20", etc.
    type            = "exe",                -- "exe" (default), "gui", "static_lib", "shared_lib", "header_only"
    src_dir         = "src",                -- Source root prepended to relative `files` entries
    out_dir         = "build",              -- Output directory for compiled binaries
    output          = "my_app",             -- Output binary/library base name

    files           = {"*.cpp"},            -- Explicit files, globs ("*.cpp", "**.cpp"), or directories
    exclude         = {"*_test.cpp"},       -- Patterns excluded from globs
    include_dirs    = {"include"},          -- Header search paths (-I)
    system_includes = {},                   -- External/3rd-party include paths (-isystem)
    defines         = {"APP_VERSION=1"},    -- Preprocessor definitions (-D)

    lib_dirs        = {},                   -- Library search directories (-L)
    libs            = {"pthread", "m"},     -- Linked libraries (-l)
    linker_flags    = {},                   -- Extra linker options
    framework_paths = {},                   -- macOS framework search dirs (-F)
    frameworks      = {},                   -- macOS frameworks (-framework)

    warnings        = {"all", "extra"},     -- Compiler warnings (-W) or "off" | "default" | "high" | "extra"
    warnings_as_errors = false,             -- Treat warnings as errors (-Werror)
    flags           = {},                   -- Extra compiler flags
    optimization    = "-O2",                -- Optimization level ("-O0", "-O2", "-O3", "-Os", "-Ofast")
    debugging       = false,                -- Emit debug symbols (-g)
    lto             = false,                -- Link-time optimization (true or "-flto")
    sanitizers      = {},                   -- e.g. {"address", "undefined"}
    profiling       = "",                   -- e.g. "-pg"

    env_vars        = {},                   -- Environment variables applied during build/run
    hooks           = {                     -- Pre-build / pre-link / post-build scripts or commands
        pre_build  = "scripts/pre_build.sh",
        post_build = "scripts/post_build.sh",
    },
    platforms       = {                     -- Per-OS overrides (defines, libs, flags, linker_flags, exclude)
        linux   = { libs = {"dl"} },
        windows = { defines = {"WIN32_LEAN_AND_MEAN"} },
        macos   = {},
    },
    project_metadata = {
        name    = "MyProject",
        version = "0.1.0",
        author  = "",
    },
}
```

### 2. Multi-Target `blmake.lua`

As your project grows into static/shared libraries plus one or more executables, add a `targets` table—top-level `Build` fields (`std`, `compiler`, `warnings`, `defines`, `lto`, etc.) cascade automatically as defaults into every target:

```lua
Build = {
    name     = "MyWorkspace",
    std      = "c++20",
    warnings = {"all", "extra"},

    targets = {
        {
            name            = "core_lib",
            type            = "static_lib",
            files           = {"libs/core/src/**.cpp"},
            public_includes = {"libs/core/include"}, -- Inherited automatically by targets linking "core_lib"
            public_defines  = {"CORE_STATIC=1"},
        },
        {
            name  = "my_app",
            type  = "exe",
            files = {"src/**.cpp"},
            libs  = {"core_lib", "pthread"},
        },
    },
}
```

### 3. Declarative TOML & Premake Script Compatibility

Prefer static TOML over Lua, or want a guided interactive setup?
- Run `blmake init` (staged `$EDITOR` wizard), `blmake init --blank` (blank self-documenting template), `blmake init --import` (import an existing CMake/Makefile/Meson/`.vcxproj` build), or `blmake toml blmake.toml` (export from `blmake.lua`).
- Run `blmake edit` anytime to update either `blmake.lua` or a TOML config through interactive plain-English terminal menus.
- Full compatibility with imperative Premake 5 scripts (`premake5.lua`) is also built in.

*(Historical note: `blmake`'s TOML front-end and Premake 5 backend engine were originally developed in a companion project named `cmake-bns` before being merged into `blmake`. For backward compatibility, `cmake-bns.toml` / `cmake-bns.lua` config filenames and a `cmake-bns` CLI symlink are still supported automatically.)*

### Examples

- [`examples/custom_example`](examples/custom_example) — Single-target C++20 application demonstrating `Build` options, metadata, and pre/post-build shell scripts.
- [`examples/multi_target`](examples/multi_target) — Multi-target workspace building a static library (`math_core`) linked into an executable (`demo_app`).

---

## Attribution & License

`blmake` is licensed under the **[BSD 3-Clause License](LICENSE.txt)**.

- `blmake` declarative front-ends, direct/incremental build engine, CMake exporter, and build-system analyzer — Copyright &copy; 2024–2026 Bland Logic LLC and contributors (BSD 3-Clause).
- Built upon and compatible with [**Premake 5 (`premake/premake-core`)**](https://github.com/premake/premake-core) — Copyright &copy; 2003–2026 Jess Perkins and individual Premake contributors (BSD 3-Clause).
- Bundled third-party libraries in `contrib/` and `binmodules/` (Lua 5.3, zlib, libzip, libcurl, Mbed TLS, LuaSocket) are distributed under their respective open-source licenses; see [`LICENSE.txt`](LICENSE.txt) for details.
