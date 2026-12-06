#pragma once

#include <unordered_map>
#include "utils.hpp"
#include "build.hpp"
#include "os.hpp"

size_t handle_cl_args(int argc, char** argv, const BuildConfig& cfg);
size_t check_for_gen_arg(int argc, char** argv);

namespace Cmake
{
    std::string get_cmake_contents(const BuildConfig& cfg);
    std::string generate_cmake_build(const BuildConfig& cfg);
    size_t handle_template_generation(const BuildConfig& cfg);
    std::string populate_cmake_template(const BuildConfig& cfg, const std::string& contents);
    std::string populate_simple_build_cmake_template(const BuildConfig& cfg, const std::string& contents);
    std::string populate_tiny_build_cmake_template(const BuildConfig& cfg, const std::string& contents);
    std::string populate_full_build_cmake_template(const BuildConfig& cfg, const std::string& contents);
    void insert_into_multiline_parens(std::vector<std::string>*& vec, const std::string& field, std::string& value);
    void insert_into_quotes(std::vector<std::string>*& vec, const std::string& field, const std::string& value);
    void insert_after_leading_paren(std::vector<std::string>*& vec, const std::string& field, const std::string& value);
    void insert_before_trailing_paren(std::vector<std::string>*& vec, const std::string& field, const std::string& value);
    void insert_after_slash(std::vector<std::string>*& vec, const std::string& field, const std::string& value);
};

namespace Premake
{
    size_t handle_template_generation(const BuildConfig& cfg);
    std::string generate_premake_build(const BuildConfig& cfg);
    std::string get_premake_contents(const BuildConfig& cfg);
    std::string populate_premake_template(const BuildConfig& cfg, const std::string& contents);
    std::string populate_tiny_build_premake_template(const BuildConfig& cfg, const std::string& contents);
    std::string populate_simple_build_premake_template(const BuildConfig& cfg, const std::string& contents);
    std::string populate_full_build_premake_template(const BuildConfig& cfg, const std::string& contents);
    void insert_field_str(std::vector<std::string>*& vec, const std::string& field, std::string& value);
    void insert_field_tbl(std::vector<std::string>*& vec, const std::string& field, std::string& value);
};

namespace Watcher
{
    size_t generate_watcher_structure(const BuildConfig& cfg);
};

namespace Blmake
{
    size_t generate_full_build();
    size_t generate_build();
    size_t generate_simple_build();
    size_t generate_tiny_build();
    size_t generate_test_build();
    size_t handle_template_generation(int argc, char** argv);
};
