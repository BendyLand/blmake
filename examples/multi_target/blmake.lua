-- Multi-target blmake.lua example:
-- Provide only what you know as the developer (files, include paths, libs).
-- From this single file you can:
--   blmake run              -> compile & run directly (zero build-file clutter!)
--   blmake ninja / gmake    -> generate native Ninja or GNU Make build files
--   blmake vs2022 / xcode4  -> generate Visual Studio or Xcode IDE projects
--   blmake cmake            -> export a modern CMakeLists.txt
--   blmake premake          -> export a standalone premake5.lua
--   blmake compdb           -> export compile_commands.json for clangd

Build = {
    name     = "MultiTargetDemo",
    std      = "c++20",
    warnings = {"all", "extra"},

    targets = {
        {
            name            = "math_core",
            type            = "static_lib",
            files           = {"libs/math_core/src/*.cpp"},
            public_includes = {"libs/math_core/include"},
        },
        {
            name  = "demo_app",
            type  = "exe",
            files = {"src/*.cpp"},
            libs  = {"math_core"},
        },
    },
}
