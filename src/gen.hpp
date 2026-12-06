#pragma once

#include <string>
#include <vector>
#include "utils.hpp"
#include "build.hpp"
#include "os.hpp"

size_t handle_cl_args(int argc, char** argv, const BuildConfig& cfg);
size_t check_for_gen_arg(int argc, char** argv);

namespace Cmake
{
    std::string generate_cmake_build(const BuildConfig& cfg);
    size_t handle_template_generation(const BuildConfig& cfg);
};

namespace Premake
{
    std::string generate_premake_build(const BuildConfig& cfg);
    size_t handle_template_generation(const BuildConfig& cfg);
};

namespace CompileCommands
{
    std::string generate_compile_commands(const BuildConfig& cfg);
    size_t handle_generation(const BuildConfig& cfg);
};

namespace Watcher
{
    size_t enable_watcher(const BuildConfig& cfg);
    size_t disable_watcher(const BuildConfig& cfg);
};

namespace Blmake
{
    std::string align_lua_comments(const std::string& content);
    size_t align_config_file(const std::string& path = "./blmake.lua");
    std::string generate_config_contents(const std::string& tier);
    size_t write_config(const std::string& tier, bool force);
    size_t handle_template_generation(int argc, char** argv);
};
