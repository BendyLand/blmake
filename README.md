# blmake (Unified `blmake` + `cmake-bns`)

A single, dependency-free C/C++ build tool and multi-backend build-system generator combining **`blmake`**'s zero-ceremony Lua configuration and direct/incremental compiler with **`cmake-bns`**'s embedded Lua runtime, deep `#include` / build-file analyzer, interactive TOML/menu wizards, and full Premake 5 build-generation backends.

---

## Core Idea & Unified Workflow

As a developer, you only provide the project facts you actually know—**source files/globs, include directories, library paths, linked libraries, and language standard**—without writing CMake boilerplate or imperative Premake filter DSLs:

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

From that single minimal file (or its declarative `cmake-bns.toml` / `blmake.toml` counterpart), the unified pipeline gives you every workflow in one standalone binary:

1. **Zero-Clutter Direct & Incremental Compilation (`blmake build`, `blmake watch`, `blmake run`):**
   Compile and run immediately without cluttering your repository with generated Makefiles—or opt into 64-bit FNV-1a content-hashed incremental object caching in `.blmake/` via `blmake watch`.
2. **Native Multi-Config Build Files & IDE Projects (`gmake`, `ninja`, `vs2022`, `xcode4`, `codelite`):**
   Feed `blmake.lua` (or `cmake-bns.toml`) directly in memory into the `cmake-bns` Premake baking engine to generate multi-configuration (`Debug` / `Release`) GNU Makefiles, Ninja files, Visual Studio solutions, or Xcode projects—with zero intermediate files.
3. **Portable Build Script & LSP Export (`cmake`, `premake`, `toml`, `compdb`):**
   Export a clean, modern `CMakeLists.txt` (single- or multi-target), a standalone upstream-compatible `premake5.lua`, a self-documenting `cmake-bns.toml`, or `compile_commands.json` for `clangd`.
4. **Deep Source `#include` & Existing Build Importer (`gen`, `init`, `edit`):**
   Drop into an unconfigured C/C++ directory—or an existing CMake / Makefile / Meson / `.vcxproj` codebase—and run `blmake gen simple` (or `blmake init` / `blmake edit`) to auto-detect targets, include roots, `#include`-inferred system libraries, and compiler standards.

---

## Building from Source

Requires only a C compiler (`gcc`, `clang`, or MSVC) and `make`. Lua 5.3 and all core scripts are embedded directly into the standalone binary (no system `liblua-dev` required):

```bash
make                # Bootstraps bin/release/blmake (plus bin/release/cmake-bns & ./blmake)
make test           # Runs the automated test suite
sudo make install   # Optional: installs blmake & cmake-bns to /usr/local/bin
```

*(You can also run `./Bootstrap.sh` on Linux/macOS/BSD or `Bootstrap.bat` on Windows directly.)*

---

## CLI Quick Reference

```text
# Build, Run & Incremental Cache
blmake [help] (-h, --help)         Show the help menu (default when invoked with no args)
blmake build                       Compile project (direct/incremental for blmake.lua, or --backend=...)
blmake rebuild (-B)                Force a full clean recompile
blmake run [-- args...]            Compile (if needed) and run executable, forwarding args
blmake watch [clean|off]           Enable, reset, or disable .blmake/ incremental build cache
blmake clean                       Remove built binaries, .blmake/ cache, and generated build dirs

# Authoring & Updating Configs
blmake gen [tier] [-f|--force]     Generate blmake.lua with deep-scanned defaults
                                   Tiers: full (default), build, simple, tiny, test
blmake align [file]                Align inline '--' comments in blmake.lua
blmake edit                        Interactive terminal menu editor (supports BOTH blmake.lua & .toml!)
blmake init [--blank|--import]     Guided $EDITOR staged TOML wizard (writes cmake-bns.toml)

# Exporting Portable Build Configs & LSP Database
blmake [gen] cmake                 Export modern CMakeLists.txt (single or multi-target)
blmake [gen] premake               Export standalone premake5.lua
blmake [gen] toml [file]           Export declarative cmake-bns.toml / blmake.toml
blmake [gen] compdb (or clangd)    Generate compile_commands.json for clangd / LSP

# Generating Native Build Systems & IDE Projects (via cmake-bns engine)
blmake gmake (or make)             Generate GNU Makefiles (Debug & Release)
blmake ninja                       Generate Ninja build files (build/build.ninja)
blmake vs2022 (or vs)              Generate Visual Studio 2022 .sln & .vcxproj
blmake xcode4 (or xcode)           Generate macOS Xcode .xcodeproj
blmake codelite                    Generate CodeLite workspace & projects
```

---

## Multi-Target `blmake.lua`

As a project grows from a single binary into libraries + executables, `blmake.lua` scales naturally by adding a `targets` list—inheriting top-level defaults (`std`, `compiler`, `warnings`, `defines`) automatically:

```lua
Build = {
    name     = "MyWorkspace",
    std      = "c++20",
    warnings = {"all", "extra"},

    targets = {
        {
            name            = "core_lib",
            type            = "static_lib", -- "exe" | "gui" | "static_lib" | "shared_lib" | "header_only"
            files           = {"libs/core/src/**.cpp"},
            public_includes = {"libs/core/include"},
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

See [`examples/custom_example`](examples/custom_example) (single-target with pre/post-build hooks) and [`examples/multi_target`](examples/multi_target) (static library + executable) for ready-to-run examples.

---

## License

BSD 3-Clause (retaining full upstream Premake 5 compatibility; Lua runtime &copy; TeCGraf, PUC-Rio).
