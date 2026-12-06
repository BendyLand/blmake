#pragma once

#include <iostream>
#include <vector>
#include <string>
#include <utility>
#include <unordered_map>
#include <filesystem>
#include <algorithm>
#include "utils.hpp"
#include "os.hpp"

struct ProjectMetadata {
    std::string name;
    std::string version;
    std::string author;
};

struct BuildConfig {
    std::string table_name;
    std::string compiler;
    std::string std_ver;
    std::string src_dir;
    std::string out_dir;
    std::string output;

    std::vector<std::string> files;
    std::vector<std::string> exclude;
    std::vector<std::string> include_dirs;
    std::vector<std::string> defines;
    std::vector<std::string> lib_dirs;
    std::vector<std::string> libs;
    std::vector<std::string> linker_flags;
    std::vector<std::string> framework_paths;
    std::vector<std::string> frameworks;
    std::vector<std::string> warnings;
    std::vector<std::string> flags;

    std::string optimization;
    bool debugging = false;
    std::string lto;
    std::string profiling;
    std::string build_type;

    std::vector<std::pair<std::string, std::string>> env_vars;
    std::string pre_build;
    std::string post_build;
    ProjectMetadata metadata;

    bool is_cpp() const;
    std::string project_name() const;
    std::string project_version() const;
    std::string std_flag() const;
    std::string compile_flags() const;
    std::string link_flags() const;
    std::string cmake_standard() const;
    std::string premake_dialect() const;
    std::vector<std::string> source_paths() const;
    std::string output_path() const;
    std::string resolved_binary_path() const;
    std::string watcher_dir() const;
    std::string object_path_for(const std::string& source_path) const;
};

BuildConfig load_build_config(lua_State* L);
std::string get_blmake_config_type(lua_State* L);

void apply_env_vars(const BuildConfig& cfg);
void ensure_output_dir(const BuildConfig& cfg);

std::string construct_build_command(const BuildConfig& cfg);

int execute_build(const BuildConfig& cfg, bool force_rebuild = false);
int run_built_project(const BuildConfig& cfg, const std::vector<std::string>& args);
int clean_project(const BuildConfig& cfg);

void run_pre_build_script(const BuildConfig& cfg);
void run_post_build_script(const BuildConfig& cfg);
void clean_watcher_cache(const BuildConfig& cfg);
