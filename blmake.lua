-- Self-build config for blmake!

Build = {
    compiler = "g++",
    std = "c++20",
    src_dir = "src",
    files = {"*.cpp"},
    exclude = {"test.cpp"},
    include_dirs = {"/usr/include/lua5.3"},
    libs = {"lua5.3"},
    warnings = {"all", "extra"},
    output = "main",
    debugging = false,
}
