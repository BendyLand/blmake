-- Self-build config for blmake!

Build = {
    compiler = "g++",
    std = "c++20",
    src_dir = "src",
    files = {"*.cpp"},
    include_dirs = {"/usr/include/lua5.4"},
    libs = {"lua5.4"},
    warnings = {"all", "extra"},
    optimization = "-O2",
    output = "blmake",
    debugging = false,
}
