#include "gen.hpp"
#include "templates/blmake/full_build_template.h"
#include "templates/blmake/build_template.h"
#include "templates/blmake/simple_build_template.h"
#include "templates/blmake/tiny_build_template.h"
#include "templates/blmake/test_build_template.h"
#include "templates/premake/full_build_premake.h"
#include "templates/premake/build_premake.h"
#include "templates/premake/simple_build_premake.h"
#include "templates/premake/tiny_build_premake.h"
#include "templates/premake/test_build_premake.h"
#include "templates/cmake/full_build_cmake.h"
#include "templates/cmake/simple_build_cmake.h"
#include "templates/cmake/tiny_build_cmake.h"
#if defined(OS_MACOS)
#include "watcher_config_macos.hpp"
#elif defined(OS_LINUX)
#include "watcher_config_linux.hpp"
#endif

namespace {

enum class ConfigComplexity { Tiny, Simple, Full };

ConfigComplexity classify_config(const BuildConfig& cfg)
{
    bool has_full_features =
        !cfg.defines.empty() || !cfg.warnings.empty() || !cfg.flags.empty() ||
        !cfg.optimization.empty() || !cfg.profiling.empty() || !cfg.lto.empty() ||
        !cfg.framework_paths.empty() || !cfg.frameworks.empty() ||
        !cfg.linker_flags.empty() || !cfg.build_type.empty();
    if (has_full_features) return ConfigComplexity::Full;

    bool has_simple_features =
        !cfg.std_ver.empty() || !cfg.include_dirs.empty() ||
        !cfg.lib_dirs.empty() || !cfg.libs.empty() ||
        !cfg.out_dir.empty() || !cfg.pre_build.empty() ||
        !cfg.post_build.empty() || cfg.debugging;
    if (has_simple_features) return ConfigComplexity::Simple;

    return ConfigComplexity::Tiny;
}

std::string prefixed_list(const std::vector<std::string>& items, const std::string& prefix)
{
    std::vector<std::string> out;
    out.reserve(items.size());
    for (const std::string& item : items) {
        if (!item.empty()) out.push_back(prefix + item);
    }
    return join(out, " ");
}

std::string premake_language(const BuildConfig& cfg)
{
    return cfg.is_cpp() ? "C++" : "C";
}

} // namespace

namespace Cmake
{
    std::string get_cmake_contents(const BuildConfig& cfg)
    {
        ConfigComplexity tier = classify_config(cfg);
        if (tier == ConfigComplexity::Tiny) {
            return std::string(reinterpret_cast<const char*>(tiny_build_cmake_txt), tiny_build_cmake_txt_len);
        }
        if (tier == ConfigComplexity::Simple) {
            return std::string(reinterpret_cast<const char*>(simple_build_cmake_txt), simple_build_cmake_txt_len);
        }
        return std::string(reinterpret_cast<const char*>(full_build_cmake_txt), full_build_cmake_txt_len);
    }

    std::string generate_cmake_build(const BuildConfig& cfg)
    {
        std::string contents = get_cmake_contents(cfg);
        return populate_cmake_template(cfg, contents);
    }

    size_t handle_template_generation(const BuildConfig& cfg)
    {
        std::string contents = generate_cmake_build(cfg);
        size_t err = write_string_to_file("./CMakeLists.txt", contents);
        if (err == 0) std::cout << "CMakeLists.txt generated successfully!" << std::endl;
        return err;
    }

    std::string populate_cmake_template(const BuildConfig& cfg, const std::string& contents)
    {
        ConfigComplexity tier = classify_config(cfg);
        if (tier == ConfigComplexity::Tiny) {
            return populate_tiny_build_cmake_template(cfg, contents);
        }
        if (tier == ConfigComplexity::Simple) {
            return populate_simple_build_cmake_template(cfg, contents);
        }
        return populate_full_build_cmake_template(cfg, contents);
    }

    void insert_into_quotes(std::vector<std::string>*& vec, const std::string& field, const std::string& value)
    {
        size_t idx = find(*vec, field);
        if (idx == SIZE_T_MAX) return;
        size_t dq_idx = (*vec)[idx].find("\"");
        if (dq_idx == std::string::npos || (*vec)[idx][dq_idx+1] != '"') return;
        std::string new_line = (*vec)[idx].insert(dq_idx+1, value);
        (*vec)[idx] = new_line;
    }

    void insert_after_leading_paren(std::vector<std::string>*& vec, const std::string& field, const std::string& value)
    {
        size_t idx = find(*vec, field);
        if (idx == SIZE_T_MAX) return;
        size_t p_idx = (*vec)[idx].find("(");
        if (p_idx == std::string::npos || isalnum((*vec)[idx][p_idx+1])) return;
        std::string new_line = (*vec)[idx].insert(p_idx+1, value);
        (*vec)[idx] = new_line;
    }

    void insert_into_middle_of_parens(std::vector<std::string>*& vec, const std::string& field, const std::string& value)
    {
        size_t idx = search(*vec, field);
        if (idx == SIZE_T_MAX) return;
        size_t s_idx = (*vec)[idx].find("  ");
        if (s_idx == std::string::npos) return;
        std::string new_line = (*vec)[idx].insert(s_idx+1, value);
        (*vec)[idx] = new_line;
    }

    void insert_before_trailing_paren(std::vector<std::string>*& vec, const std::string& field, const std::string& value)
    {
        size_t idx = find(*vec, field);
        if (idx == SIZE_T_MAX) return;
        size_t p_idx = (*vec)[idx].find(")");
        if (p_idx == std::string::npos || (p_idx + 1 < (*vec)[idx].size() && isalnum((*vec)[idx][p_idx+1]))) return;
        std::string new_line = (*vec)[idx].insert(p_idx, value);
        remove_space_after_slash(new_line);
        if (new_line.find("//") != std::string::npos) {
            new_line.erase(new_line.find("//"), 1);
        }
        (*vec)[idx] = new_line;
    }

    void insert_after_slash(std::vector<std::string>*& vec, const std::string& field, const std::string& value)
    {
        size_t base = search(*vec, field);
        if (base == SIZE_T_MAX || base + 2 >= vec->size()) return;
        size_t idx = base + 2;
        rtrim((*vec)[idx], " ");
        if (!(*vec)[idx].ends_with("/")) return;
        (*vec)[idx] += value;
    }

    void insert_into_multiline_parens(std::vector<std::string>*& vec, const std::string& field, std::string& value)
    {
        size_t idx = find(*vec, field);
        if (idx == SIZE_T_MAX) return;
        while (idx < vec->size() && !(*vec)[idx].empty()) idx++;
        if (idx >= vec->size()) return;
        add_all_leading_tabs(value);
        (*vec)[idx] = value;
    }

    std::string populate_full_build_cmake_template(const BuildConfig& cfg, const std::string& contents)
    {
        std::string result = contents;
        std::vector<std::string> temp_vec = split(result, "\n");
        std::vector<std::string>* lines = &temp_vec;

        std::string compilation_flags =
            prefixed_list(cfg.warnings, "-W") + " " +
            prefixed_list(cfg.defines, "-D") + " " +
            cfg.profiling + " " +
            cfg.optimization + " " +
            cfg.lto + " " +
            join(cfg.flags, " ");
        compilation_flags = remove_extra_spaces(compilation_flags);
        trim(compilation_flags, " ");

        std::string files = join(cfg.source_paths(), "\n");
        std::string target_name = cfg.output.empty() ? cfg.project_name() : cfg.output;
        std::unordered_map<std::string, std::string> str_keywords = {
            {"CMAKE_CXX_COMPILER", cfg.compiler},
            {"COMPILATION_FLAGS", compilation_flags},
            {"CMAKE_PREFIX_PATH", join(cfg.framework_paths, ";")},
        };

        std::string all_deps = join(cfg.libs, " ") + " " + join(cfg.frameworks, " ");
        trim(all_deps, " ");
        all_deps = replace_all(all_deps, " ", "\n");

        std::unordered_map<std::string, std::string> mline_paren_keywords = {
            {"set(SOURCE_FILES", files},
            {"target_link_libraries(", all_deps},
        };
        std::unordered_map<std::string, std::string> leading_paren_keywords = {
            {"project(", cfg.project_name()},
            {"add_executable(", target_name},
            {"target_compile_options(", target_name},
            {"target_link_libraries(", target_name},
        };
        std::string dialect = cfg.cmake_standard();
        std::unordered_map<std::string, std::string> trailing_paren_keywords = {
            {"CMAKE_CXX_STANDARD", dialect},
            {"CMAKE_CXX_STANDARD_REQUIRED", dialect.empty() ? "OFF" : "ON"},
            {"set(CMAKE_BUILD_TYPE", cfg.build_type.empty() ? "Debug" : cfg.build_type},
            {"include_directories(", join(cfg.include_dirs, " ")},
            {"CMAKE_RUNTIME_OUTPUT_DIRECTORY ", cfg.out_dir},
            {"link_directories(", join(cfg.lib_dirs, " ")},
        };
        std::unordered_map<std::string, std::string> trailing_slash_keywords = {
            {"PRE_BUILD", cfg.pre_build},
            {"POST_BUILD", cfg.post_build},
        };
        std::unordered_map<std::string, std::string> middle_of_parens_keywords = {
            {"PRE_BUILD", target_name},
            {"POST_BUILD", target_name},
        };

        for (auto& [k, v] : str_keywords) insert_into_quotes(lines, k, v);
        for (auto& [k, v] : mline_paren_keywords) insert_into_multiline_parens(lines, k, v);
        for (auto& [k, v] : leading_paren_keywords) insert_after_leading_paren(lines, k, v);
        for (auto& [k, v] : trailing_paren_keywords) insert_before_trailing_paren(lines, k, v);
        for (auto& [k, v] : trailing_slash_keywords) insert_after_slash(lines, k, v);
        for (auto& [k, v] : middle_of_parens_keywords) insert_into_middle_of_parens(lines, k, v);

        return join(*lines, "\n");
    }

    std::string populate_tiny_build_cmake_template(const BuildConfig& cfg, const std::string& contents)
    {
        std::string result = contents;
        std::vector<std::string> temp_vec = split(result, "\n");
        std::vector<std::string>* lines = &temp_vec;
        std::string files = join(cfg.source_paths(), "\n");
        std::string target_name = cfg.output.empty() ? cfg.project_name() : cfg.output;
        std::unordered_map<std::string, std::string> mline_paren_keywords = {
            {"SOURCE_FILES", files},
        };
        std::unordered_map<std::string, std::string> leading_paren_keywords = {
            {"project(", cfg.project_name()},
            {"add_executable(", target_name},
        };
        for (auto& [k, v] : mline_paren_keywords) insert_into_multiline_parens(lines, k, v);
        for (auto& [k, v] : leading_paren_keywords) insert_after_leading_paren(lines, k, v);
        return join(*lines, "\n");
    }

    std::string populate_simple_build_cmake_template(const BuildConfig& cfg, const std::string& contents)
    {
        std::string result = contents;
        std::vector<std::string> temp_vec = split(result, "\n");
        std::vector<std::string>* lines = &temp_vec;
        std::string files = join(cfg.source_paths(), "\n");
        std::string target_name = cfg.output.empty() ? cfg.project_name() : cfg.output;
        std::unordered_map<std::string, std::string> str_keywords = {
            {"CMAKE_CXX_COMPILER", cfg.compiler},
        };
        std::unordered_map<std::string, std::string> mline_paren_keywords = {
            {"SOURCE_FILES", files},
        };
        std::unordered_map<std::string, std::string> leading_paren_keywords = {
            {"project(", cfg.project_name()},
            {"add_executable(", target_name},
            {"target_link_libraries(", target_name},
        };
        std::string dialect = cfg.cmake_standard();
        std::unordered_map<std::string, std::string> trailing_paren_keywords = {
            {"CMAKE_CXX_STANDARD", dialect},
            {"CMAKE_CXX_STANDARD_REQUIRED", dialect.empty() ? "OFF" : "ON"},
            {"include_directories(", join(cfg.include_dirs, " ")},
            {"CMAKE_RUNTIME_OUTPUT_DIRECTORY ", cfg.out_dir},
            {"target_link_libraries(", join(cfg.libs, " ")},
            {"link_directories(", join(cfg.lib_dirs, " ")},
        };
        std::unordered_map<std::string, std::string> trailing_slash_keywords = {
            {"PRE_BUILD", cfg.pre_build},
            {"POST_BUILD", cfg.post_build},
        };
        std::unordered_map<std::string, std::string> middle_of_parens_keywords = {
            {"PRE_BUILD", target_name},
            {"POST_BUILD", target_name},
        };
        for (auto& [k, v] : str_keywords) insert_into_quotes(lines, k, v);
        for (auto& [k, v] : mline_paren_keywords) insert_into_multiline_parens(lines, k, v);
        for (auto& [k, v] : leading_paren_keywords) insert_after_leading_paren(lines, k, v);
        for (auto& [k, v] : trailing_paren_keywords) insert_before_trailing_paren(lines, k, v);
        for (auto& [k, v] : trailing_slash_keywords) insert_after_slash(lines, k, v);
        for (auto& [k, v] : middle_of_parens_keywords) insert_into_middle_of_parens(lines, k, v);
        return join(*lines, "\n");
    }
};

size_t check_for_gen_arg(int argc, char** argv)
{
    if (argc > 1 && std::string(argv[1]) == "gen") {
        return Blmake::handle_template_generation(argc, argv);
    }
    return 2;
}

size_t handle_cl_args(int argc, char** argv, const BuildConfig& cfg)
{
    std::string cmd = argv[1];
    if (cmd == "help" || cmd == "-h" || cmd == "--help") {
        print_help_menu();
        return 0;
    }
    else if (cmd == "align") {
        //todo: write function below
        // align_config_comments();
        return 0;
    }
    else if (cmd == "watch") {
        if (argc > 2 && std::string(argv[2]) == "clean") {
            clean_prev_json(cfg);
            return 0;
        }
        return Watcher::generate_watcher_structure(cfg);
    }
    else if (cmd == "gen" && argc > 2) {
        std::string sub = to_lower(argv[2]);
        if (sub == "premake") {
            return Premake::handle_template_generation(cfg);
        }
        else if (sub == "cmake") {
            return Cmake::handle_template_generation(cfg);
        }
    }
    else if (cmd == "premake") {
        return Premake::handle_template_generation(cfg);
    }
    else if (cmd == "cmake") {
        return Cmake::handle_template_generation(cfg);
    }
    return 1;
}

namespace Premake
{
    std::string generate_premake_build(const BuildConfig& cfg)
    {
        std::string contents = get_premake_contents(cfg);
        return populate_premake_template(cfg, contents);
    }

    std::string get_premake_contents(const BuildConfig& cfg)
    {
        ConfigComplexity tier = classify_config(cfg);
        if (tier == ConfigComplexity::Tiny) {
            return std::string(reinterpret_cast<const char*>(tiny_build_premake_txt), tiny_build_premake_txt_len);
        }
        if (tier == ConfigComplexity::Simple) {
            return std::string(reinterpret_cast<const char*>(simple_build_premake_txt), simple_build_premake_txt_len);
        }
        return std::string(reinterpret_cast<const char*>(full_build_premake_txt), full_build_premake_txt_len);
    }

    size_t handle_template_generation(const BuildConfig& cfg)
    {
        std::string contents = generate_premake_build(cfg);
        size_t err = write_string_to_file("./premake5.lua", contents);
        if (err == 0) std::cout << "Premake file generated successfully!" << std::endl;
        return err;
    }

    void insert_field_str(std::vector<std::string>*& vec, const std::string& field, std::string& value)
    {
        size_t idx = find(*vec, field);
        if (idx == SIZE_T_MAX) return;
        size_t dq_idx = (*vec)[idx].find("\"");
        if (dq_idx == std::string::npos || (*vec)[idx][dq_idx+1] != '"') return;
        std::string new_line = (*vec)[idx].insert(dq_idx+1, value);
        (*vec)[idx] = new_line;
    }

    void insert_field_tbl(std::vector<std::string>*& vec, const std::string& field, std::string& value)
    {
        if (value.empty()) return;
        size_t idx = find(*vec, field);
        if (idx == SIZE_T_MAX) return;
        size_t b_idx = (*vec)[idx].find("{}");
        if (b_idx == std::string::npos) return;
        value = add_quotes_and_commas(value);
        std::string new_line = (*vec)[idx].insert(b_idx+1, value + " ");
        b_idx = (*vec)[idx].find("{");
        new_line = new_line.insert(b_idx+1, " ");
        (*vec)[idx] = new_line;
    }

    std::string populate_full_build_premake_template(const BuildConfig& cfg, const std::string& contents)
    {
        std::string result = contents;
        std::vector<std::string> temp_vec = split(result, "\n");
        std::vector<std::string>* lines = &temp_vec;

        std::string proj = cfg.project_name();
        std::string out_dir = cfg.out_dir.empty() ? "./" : cfg.out_dir;
        std::unordered_map<std::string, std::string> str_keywords = {
            {"workspace", proj},
            {"location", out_dir},
            {"project", proj},
            {"language", premake_language(cfg)},
            {"targetdir", out_dir},
            {"objdir", cfg.out_dir.empty() ? "./obj" : (cfg.out_dir + "/obj")},
            {"cppdialect", cfg.premake_dialect()},
        };

        std::string options =
            prefixed_list(cfg.warnings, "-W") + " " +
            cfg.lto + " " +
            cfg.profiling + " " +
            join(cfg.flags, " ");
        options = remove_extra_spaces(options);
        trim(options, " ");

        std::unordered_map<std::string, std::string> tbl_keywords = {
            {"files", join(cfg.source_paths(), " ")},
            {"includedirs", join(cfg.include_dirs, " ")},
            {"defines", join(cfg.defines, " ")},
            {"buildoptions", options},
            {"libdirs", join(cfg.lib_dirs, " ")},
            {"links", join(cfg.libs, " ")},
            {"prebuildcommands", cfg.pre_build},
            {"postbuildcommands", cfg.post_build},
        };
        for (auto& [k, v] : str_keywords) insert_field_str(lines, k, v);
        for (auto& [k, v] : tbl_keywords) insert_field_tbl(lines, k, v);
        return join(*lines, "\n");
    }

    std::string populate_simple_build_premake_template(const BuildConfig& cfg, const std::string& contents)
    {
        std::string result = contents;
        std::vector<std::string> temp_vec = split(result, "\n");
        std::vector<std::string>* lines = &temp_vec;

        std::string proj = cfg.project_name();
        std::string out_dir = cfg.out_dir.empty() ? "./" : cfg.out_dir;
        std::unordered_map<std::string, std::string> str_keywords = {
            {"workspace", proj},
            {"location", out_dir},
            {"project", proj},
            {"language", premake_language(cfg)},
            {"targetdir", out_dir},
            {"objdir", cfg.out_dir.empty() ? "./obj" : (cfg.out_dir + "/obj")},
        };
        std::unordered_map<std::string, std::string> tbl_keywords = {
            {"files", join(cfg.source_paths(), " ")},
            {"includedirs", join(cfg.include_dirs, " ")},
        };
        for (auto& [k, v] : str_keywords) insert_field_str(lines, k, v);
        for (auto& [k, v] : tbl_keywords) insert_field_tbl(lines, k, v);
        return join(*lines, "\n");
    }

    std::string populate_tiny_build_premake_template(const BuildConfig& cfg, const std::string& contents)
    {
        std::string result = contents;
        std::vector<std::string> temp_vec = split(result, "\n");
        std::vector<std::string>* lines = &temp_vec;

        std::string proj = cfg.project_name();
        std::unordered_map<std::string, std::string> str_keywords = {
            {"workspace", proj},
            {"location", "./"},
            {"project", proj},
            {"language", premake_language(cfg)},
            {"targetdir", "./"},
            {"objdir", "./obj"},
        };
        std::unordered_map<std::string, std::string> tbl_keywords = {
            {"files", join(cfg.source_paths(), " ")},
        };
        for (auto& [k, v] : str_keywords) insert_field_str(lines, k, v);
        for (auto& [k, v] : tbl_keywords) insert_field_tbl(lines, k, v);
        return join(*lines, "\n");
    }

    std::string populate_premake_template(const BuildConfig& cfg, const std::string& contents)
    {
        ConfigComplexity tier = classify_config(cfg);
        if (tier == ConfigComplexity::Tiny) {
            return populate_tiny_build_premake_template(cfg, contents);
        }
        if (tier == ConfigComplexity::Simple) {
            return populate_simple_build_premake_template(cfg, contents);
        }
        return populate_full_build_premake_template(cfg, contents);
    }
};

namespace Blmake
{
    size_t generate_full_build()
    {
        std::string contents(reinterpret_cast<const char*>(full_build_template_txt), full_build_template_txt_len);
        size_t err = write_string_to_file("./blmake.lua", contents);
        if (err == 0) std::cout << "Config file generated successfully!" << std::endl;
        return err;
    }

    size_t generate_build()
    {
        std::string contents(reinterpret_cast<const char*>(build_template_txt), build_template_txt_len);
        size_t err = write_string_to_file("./blmake.lua", contents);
        if (err == 0) std::cout << "Config file generated successfully!" << std::endl;
        return err;
    }

    size_t generate_simple_build()
    {
        std::string contents(reinterpret_cast<const char*>(simple_build_template_txt), simple_build_template_txt_len);
        size_t err = write_string_to_file("./blmake.lua", contents);
        if (err == 0) std::cout << "Config file generated successfully!" << std::endl;
        return err;
    }

    size_t generate_tiny_build()
    {
        std::string contents(reinterpret_cast<const char*>(tiny_build_template_txt), tiny_build_template_txt_len);
        size_t err = write_string_to_file("./blmake.lua", contents);
        if (err == 0) std::cout << "Config file generated successfully!" << std::endl;
        return err;
    }

    size_t generate_test_build()
    {
        std::string contents(reinterpret_cast<const char*>(test_build_template_txt), test_build_template_txt_len);
        size_t err = write_string_to_file("./blmake.lua", contents);
        if (err == 0) std::cout << "Config file generated successfully!" << std::endl;
        return err;
    }

    size_t handle_template_generation(int argc, char** argv)
    {
        if (argc > 2) {
            std::string check = to_lower(argv[2]);
            if (check == "full") {
                std::cout << "Generating full config in blmake.lua..." << std::endl;
                if (generate_full_build()) exit(1);
            }
            else if (check == "build") {
                std::cout << "Generating standard build config in blmake.lua..." << std::endl;
                if (generate_build()) exit(1);
            }
            else if (check == "simple") {
                std::cout << "Generating simple config in blmake.lua..." << std::endl;
                if (generate_simple_build()) exit(1);
            }
            else if (check == "tiny") {
                std::cout << "Generating tiny config in blmake.lua..." << std::endl;
                if (generate_tiny_build()) exit(1);
            }
            else if (check == "test") {
                std::cout << "Generating test config in blmake.lua..." << std::endl;
                if (generate_test_build()) exit(1);
            }
            else if (check == "premake" || check == "cmake") {
                return 2;
            }
            else {
                std::cerr << "Unknown template type '" << argv[2] << "'." << std::endl;
                return 1;
            }
        }
        else {
            std::cout << "Generating full config in blmake.lua..." << std::endl;
            if (generate_full_build()) exit(1);
        }
        return 0;
    }
};

namespace Watcher
{
    size_t generate_watcher_structure(const BuildConfig& cfg)
    {
        std::string prev_json = reinterpret_cast<const char*>(watcher_prev_json);
        std::string watch_dir = cfg.watcher_dir();
        std::filesystem::create_directories(watch_dir);
    #if OS_UNIX_LIKE_DEFINED
        size_t err1 = write_binary_data_to_file(watch_dir + "/watcher", watcher_watcher, watcher_watcher_len);
        ensure_executable((watch_dir + "/watcher").c_str());
    #else
        size_t err1 = 0; //! temporary until Windows implementation works
    #endif
        size_t err2 = write_string_to_file(watch_dir + "/prev.json", prev_json);
        size_t err3 = write_string_to_file(watch_dir + "/recompile_list.txt", "");
        size_t any_err = err1 | err2 | err3;
        if (any_err == 0) std::cout << "Watcher structure generated successfully!" << std::endl;
        return any_err;
    }
};
