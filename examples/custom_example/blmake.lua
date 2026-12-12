-- Example blmake config demonstrating hooks, build options, and metadata.
-- Run `../blmake run` from this directory to build and run!

Build = {
    compiler = "g++",
    std = "c++20",
    files = {"main.cpp", "utils.cpp"},
    out_dir = "build",
    output = "example_app",

    defines = {"DEBUG"},
    warnings = {"all", "extra"},
    optimization = "-O2",
    debugging = false,
    libs = {"m", "pthread"},

    hooks = {
        pre_build = "scripts/pre_build.sh",
        post_build = "scripts/post_build.sh",
    },

    project_metadata = {
        name = "CustomExample",
        version = "0.1.0",
        author = "Ben",
    },
}
