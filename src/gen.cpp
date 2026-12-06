#include "gen.hpp"

namespace fs = std::filesystem;

namespace {

struct DetectedDefaults {
    std::string project_name;
    std::string compiler;
    std::string std_ver;
    std::string src_dir;
    std::string out_dir;
    std::vector<std::string> files;
    std::vector<std::string> include_dirs;
};

bool is_cpp_source_ext(const std::string& filename)
{
    return ends_with_any(filename, {".cpp", ".cc", ".cxx", ".c++", ".C"});
}

bool is_c_source_ext(const std::string& filename)
{
    return filename.ends_with(".c");
}

std::vector<std::string> scan_dir_sources(const fs::path& dir)
{
    std::vector<std::string> found;
    if (!fs::exists(dir) || !fs::is_directory(dir)) return found;
    for (const auto& entry : fs::directory_iterator(dir)) {
        if (!entry.is_regular_file()) continue;
        std::string name = entry.path().filename().string();
        if (is_cpp_source_ext(name) || is_c_source_ext(name)) {
            found.push_back(name);
        }
    }
    std::sort(found.begin(), found.end());
    return found;
}

std::string sanitize_identifier(const std::string& raw)
{
    std::string out;
    for (char c : raw) {
        if (isalnum(static_cast<unsigned char>(c)) || c == '_' || c == '-') {
            out += c;
        }
        else if (c == ' ' || c == '.') {
            out += '_';
        }
    }
    return out.empty() ? "app" : out;
}

DetectedDefaults detect_project_defaults()
{
    DetectedDefaults d;
    std::error_code ec;
    fs::path cwd = fs::current_path(ec);
    d.project_name = ec ? "app" : sanitize_identifier(cwd.filename().string());

    std::vector<std::string> src_sources = scan_dir_sources("src");
    std::vector<std::string> root_sources = scan_dir_sources(".");

    std::vector<std::string> active_sources;
    if (!src_sources.empty() || (fs::is_directory("src") && root_sources.empty())) {
        d.src_dir = "src";
        active_sources = src_sources;
    }
    else {
        d.src_dir = "";
        active_sources = root_sources;
    }

    bool has_cpp = false;
    bool has_c = false;
    for (const std::string& f : active_sources) {
        if (is_cpp_source_ext(f)) has_cpp = true;
        else if (is_c_source_ext(f)) has_c = true;
    }
    bool use_cpp = has_cpp || !has_c;

#if defined(OS_MACOS)
    d.compiler = use_cpp ? "clang++" : "clang";
#else
    d.compiler = use_cpp ? "g++" : "gcc";
#endif
    d.std_ver = use_cpp ? "c++20" : "c17";

    if (active_sources.size() >= 1 && active_sources.size() <= 5) {
        d.files = active_sources;
    }
    else if (active_sources.size() > 5) {
        if (has_cpp) d.files.push_back("*.cpp");
        if (has_c) d.files.push_back("*.c");
    }

    if (fs::is_directory("include")) {
        d.include_dirs.push_back("include");
    }
    if (fs::is_directory("build")) {
        d.out_dir = "build";
    }

    return d;
}

std::string format_lua_list(const std::vector<std::string>& items)
{
    if (items.empty()) return "{}";
    std::vector<std::string> quoted;
    quoted.reserve(items.size());
    for (const std::string& item : items) {
        quoted.push_back("\"" + item + "\"");
    }
    return "{" + join(quoted, ", ") + "}";
}

size_t find_inline_lua_comment(const std::string& line)
{
    size_t first_non_space = line.find_first_not_of(" \t");
    if (first_non_space == std::string::npos) return std::string::npos;
    if (line.substr(first_non_space, 2) == "--") return std::string::npos;

    bool in_double = false;
    bool in_single = false;
    for (size_t i = first_non_space; i + 1 < line.size(); ++i) {
        char c = line[i];
        if (c == '"' && !in_single && (i == 0 || line[i - 1] != '\\')) {
            in_double = !in_double;
        }
        else if (c == '\'' && !in_double && (i == 0 || line[i - 1] != '\\')) {
            in_single = !in_single;
        }
        else if (!in_double && !in_single && c == '-' && line[i + 1] == '-') {
            return i;
        }
    }
    return std::string::npos;
}

std::string cmake_path_expr(const std::string& path)
{
    if (path.empty()) return "\"${CMAKE_CURRENT_SOURCE_DIR}\"";
    if (fs::path(path).is_absolute()) {
        return "\"" + path + "\"";
    }
    return "\"${CMAKE_CURRENT_SOURCE_DIR}/" + path + "\"";
}

std::string cmake_hook_command(const std::string& script_path)
{
    std::string full_path = fs::path(script_path).is_absolute()
        ? ("\"" + script_path + "\"")
        : ("\"${CMAKE_CURRENT_SOURCE_DIR}/" + script_path + "\"");
    if (script_path.ends_with(".sh")) return "bash " + full_path;
    if (script_path.ends_with(".py")) return "python3 " + full_path;
    if (script_path.ends_with(".rb")) return "ruby " + full_path;
    if (script_path.ends_with(".lua")) return "lua " + full_path;
    if (script_path.ends_with(".ps1")) return "pwsh -File " + full_path;
    return full_path;
}

std::string json_escape(const std::string& s)
{
    std::string out;
    out.reserve(s.size());
    for (char c : s) {
        switch (c) {
        case '\\': out += "\\\\"; break;
        case '"':  out += "\\\""; break;
        case '\n': out += "\\n"; break;
        case '\r': out += "\\r"; break;
        case '\t': out += "\\t"; break;
        default:   out += c; break;
        }
    }
    return out;
}

} // namespace

namespace Cmake
{
    std::string generate_cmake_build(const BuildConfig& cfg)
    {
        std::ostringstream out;
        bool cpp = cfg.is_cpp();
        std::string lang = cpp ? "CXX" : "C";
        std::string proj_name = cfg.project_name();
        std::string target = cfg.output.empty() ? proj_name : cfg.output;

        out << "# CMakeLists.txt generated by blmake\n\n";
        out << "cmake_minimum_required(VERSION 3.14)\n\n";
        out << "project(" << proj_name
            << " VERSION " << cfg.project_version()
            << " LANGUAGES " << lang << ")\n\n";
        out << "set(CMAKE_EXPORT_COMPILE_COMMANDS ON)\n";

        std::string std_num = cfg.cmake_standard();
        if (!std_num.empty()) {
            bool is_gnu = to_lower(cfg.std_ver).starts_with("gnu");
            out << "set(CMAKE_" << lang << "_STANDARD " << std_num << ")\n";
            out << "set(CMAKE_" << lang << "_STANDARD_REQUIRED ON)\n";
            out << "set(CMAKE_" << lang << "_EXTENSIONS " << (is_gnu ? "ON" : "OFF") << ")\n";
        }

        if (!cfg.build_type.empty()) {
            out << "\nif(NOT CMAKE_BUILD_TYPE)\n";
            out << "    set(CMAKE_BUILD_TYPE " << cfg.build_type << ")\n";
            out << "endif()\n";
        }

        if (!cfg.out_dir.empty()) {
            out << "\nset(CMAKE_RUNTIME_OUTPUT_DIRECTORY " << cmake_path_expr(cfg.out_dir) << ")\n";
        }

        out << "\nadd_executable(" << target;
        std::vector<std::string> sources = cfg.source_paths();
        if (!sources.empty()) {
            out << "\n";
            for (const std::string& src : sources) {
                out << "    " << src << "\n";
            }
        }
        out << ")\n";

        if (!cfg.include_dirs.empty()) {
            out << "\ntarget_include_directories(" << target << " PRIVATE\n";
            for (const std::string& inc : cfg.include_dirs) {
                out << "    " << cmake_path_expr(inc) << "\n";
            }
            out << ")\n";
        }

        if (!cfg.defines.empty()) {
            out << "\ntarget_compile_definitions(" << target << " PRIVATE\n";
            for (const std::string& def : cfg.defines) {
                out << "    " << def << "\n";
            }
            out << ")\n";
        }

        std::vector<std::string> compile_opts;
        for (const std::string& w : cfg.warnings) compile_opts.push_back("-W" + w);
        for (const std::string& f : cfg.flags) compile_opts.push_back(f);
        if (!cfg.optimization.empty()) compile_opts.push_back(cfg.optimization);
        if (!cfg.profiling.empty()) compile_opts.push_back(cfg.profiling);
        if (!cfg.lto.empty()) compile_opts.push_back(cfg.lto);
        if (cfg.debugging) compile_opts.push_back("-g");
        for (const std::string& fp : cfg.framework_paths) compile_opts.push_back("-F" + fp);

        if (!compile_opts.empty()) {
            out << "\ntarget_compile_options(" << target << " PRIVATE\n";
            for (const std::string& opt : compile_opts) {
                out << "    " << opt << "\n";
            }
            out << ")\n";
        }

        if (!cfg.lib_dirs.empty()) {
            out << "\ntarget_link_directories(" << target << " PRIVATE\n";
            for (const std::string& dir : cfg.lib_dirs) {
                out << "    " << cmake_path_expr(dir) << "\n";
            }
            out << ")\n";
        }

        if (!cfg.libs.empty() || !cfg.frameworks.empty()) {
            out << "\ntarget_link_libraries(" << target << " PRIVATE\n";
            for (const std::string& lib : cfg.libs) {
                out << "    " << lib << "\n";
            }
            for (const std::string& fw : cfg.frameworks) {
                out << "    \"-framework " << fw << "\"\n";
            }
            out << ")\n";
        }

        std::vector<std::string> link_opts;
        if (!cfg.lto.empty()) link_opts.push_back(cfg.lto);
        if (!cfg.profiling.empty()) link_opts.push_back(cfg.profiling);
        for (const std::string& lf : cfg.linker_flags) link_opts.push_back(lf);
        for (const std::string& fp : cfg.framework_paths) link_opts.push_back("-F" + fp);

        if (!link_opts.empty()) {
            out << "\ntarget_link_options(" << target << " PRIVATE\n";
            for (const std::string& opt : link_opts) {
                out << "    " << opt << "\n";
            }
            out << ")\n";
        }

        if (!cfg.pre_build.empty()) {
            out << "\nadd_custom_command(TARGET " << target << " PRE_BUILD\n";
            out << "    COMMAND ${CMAKE_COMMAND} -E echo \"Running pre-build script...\"\n";
            out << "    COMMAND " << cmake_hook_command(cfg.pre_build) << "\n";
            out << ")\n";
        }

        if (!cfg.post_build.empty()) {
            out << "\nadd_custom_command(TARGET " << target << " POST_BUILD\n";
            out << "    COMMAND ${CMAKE_COMMAND} -E echo \"Running post-build script...\"\n";
            out << "    COMMAND " << cmake_hook_command(cfg.post_build) << "\n";
            out << ")\n";
        }

        return out.str();
    }

    size_t handle_template_generation(const BuildConfig& cfg)
    {
        std::string contents = generate_cmake_build(cfg);
        size_t err = write_string_to_file("./CMakeLists.txt", contents);
        if (err == 0) std::cout << "CMakeLists.txt generated successfully!" << std::endl;
        return err;
    }
};

namespace Premake
{
    std::string generate_premake_build(const BuildConfig& cfg)
    {
        std::ostringstream out;
        bool cpp = cfg.is_cpp();
        std::string proj_name = cfg.project_name();
        std::string target_dir = cfg.out_dir.empty() ? "." : cfg.out_dir;
        std::string obj_dir = cfg.out_dir.empty() ? "obj" : (cfg.out_dir + "/obj");

        out << "-- premake5.lua generated by blmake\n\n";
        out << "workspace \"" << proj_name << "\"\n";
        out << "    configurations { \"Debug\", \"Release\" }\n";
        if (!cfg.out_dir.empty()) {
            out << "    location \"" << cfg.out_dir << "\"\n";
        }

        out << "\nproject \"" << proj_name << "\"\n";
        out << "    kind \"ConsoleApp\"\n";
        out << "    language \"" << (cpp ? "C++" : "C") << "\"\n";
        if (!cfg.output.empty() && cfg.output != proj_name) {
            out << "    targetname \"" << cfg.output << "\"\n";
        }
        out << "    targetdir \"" << target_dir << "\"\n";
        out << "    objdir \"" << obj_dir << "\"\n";

        std::string dialect = cfg.premake_dialect();
        if (!dialect.empty()) {
            out << "    " << (cpp ? "cppdialect" : "cdialect") << " \"" << dialect << "\"\n";
        }

        out << "\n    files " << format_lua_list(cfg.source_paths()) << "\n";

        if (!cfg.include_dirs.empty()) {
            out << "    includedirs " << format_lua_list(cfg.include_dirs) << "\n";
        }
        if (!cfg.defines.empty()) {
            out << "    defines " << format_lua_list(cfg.defines) << "\n";
        }
        if (!cfg.lib_dirs.empty()) {
            out << "    libdirs " << format_lua_list(cfg.lib_dirs) << "\n";
        }

        std::vector<std::string> all_links = cfg.libs;
        for (const std::string& fw : cfg.frameworks) {
            all_links.push_back(fw + ".framework");
        }
        if (!all_links.empty()) {
            out << "    links " << format_lua_list(all_links) << "\n";
        }

        std::vector<std::string> build_opts;
        for (const std::string& w : cfg.warnings) build_opts.push_back("-W" + w);
        for (const std::string& f : cfg.flags) build_opts.push_back(f);
        if (!cfg.profiling.empty()) build_opts.push_back(cfg.profiling);
        for (const std::string& fp : cfg.framework_paths) build_opts.push_back("-F" + fp);
        if (!build_opts.empty()) {
            out << "    buildoptions " << format_lua_list(build_opts) << "\n";
        }

        std::vector<std::string> link_opts = cfg.linker_flags;
        for (const std::string& fp : cfg.framework_paths) link_opts.push_back("-F" + fp);
        if (!link_opts.empty()) {
            out << "    linkoptions " << format_lua_list(link_opts) << "\n";
        }

        if (!cfg.pre_build.empty()) {
            out << "    prebuildcommands " << format_lua_list({cfg.pre_build}) << "\n";
        }
        if (!cfg.post_build.empty()) {
            out << "    postbuildcommands " << format_lua_list({cfg.post_build}) << "\n";
        }

        out << "\n    filter \"configurations:Debug\"\n";
        out << "        defines { \"DEBUG\" }\n";
        out << "        symbols \"On\"\n";
        out << "        optimize \"Off\"\n";

        out << "\n    filter \"configurations:Release\"\n";
        out << "        defines { \"NDEBUG\" }\n";
        out << "        symbols \"Off\"\n";
        out << "        optimize \"Full\"\n";
        if (!cfg.lto.empty()) {
            out << "        flags { \"LinkTimeOptimization\" }\n";
        }

        return out.str();
    }

    size_t handle_template_generation(const BuildConfig& cfg)
    {
        std::string contents = generate_premake_build(cfg);
        size_t err = write_string_to_file("./premake5.lua", contents);
        if (err == 0) std::cout << "premake5.lua generated successfully!" << std::endl;
        return err;
    }
};

namespace CompileCommands
{
    std::string generate_compile_commands(const BuildConfig& cfg)
    {
        std::error_code ec;
        std::string directory = fs::current_path(ec).generic_string();
        std::vector<std::string> sources = cfg.source_paths();
        std::string base_cmd = cfg.compiler + cfg.compile_flags();

        std::ostringstream out;
        out << "[\n";
        for (size_t i = 0; i < sources.size(); ++i) {
            const std::string& src = sources[i];
            std::string obj = cfg.object_path_for(src);
            std::string cmd = base_cmd + " -c " + src + " -o " + obj;

            out << "  {\n";
            out << "    \"directory\": \"" << json_escape(directory) << "\",\n";
            out << "    \"command\": \"" << json_escape(cmd) << "\",\n";
            out << "    \"file\": \"" << json_escape(src) << "\"\n";
            out << "  }" << (i + 1 < sources.size() ? "," : "") << "\n";
        }
        out << "]\n";
        return out.str();
    }

    size_t handle_generation(const BuildConfig& cfg)
    {
        std::string contents = generate_compile_commands(cfg);
        size_t err = write_string_to_file("./compile_commands.json", contents);
        if (err == 0) std::cout << "compile_commands.json generated successfully!" << std::endl;
        return err;
    }
};

namespace Blmake
{
    std::string align_lua_comments(const std::string& content)
    {
        std::string copy = content;
        std::vector<std::string> lines = split(copy, "\n");
        std::vector<size_t> code_widths(lines.size(), std::string::npos);
        std::vector<std::string> code_parts(lines.size());
        std::vector<std::string> comment_parts(lines.size());

        for (size_t i = 0; i < lines.size(); ++i) {
            size_t pos = find_inline_lua_comment(lines[i]);
            if (pos != std::string::npos) {
                std::string left = lines[i].substr(0, pos);
                rtrim(left, " \t");
                code_parts[i] = left;
                comment_parts[i] = lines[i].substr(pos);
                code_widths[i] = left.size();
            }
        }

        size_t i = 0;
        while (i < lines.size()) {
            if (code_widths[i] == std::string::npos) {
                ++i;
                continue;
            }
            size_t start = i;
            size_t max_w = 0;
            while (i < lines.size() && code_widths[i] != std::string::npos) {
                if (code_widths[i] > max_w) max_w = code_widths[i];
                ++i;
            }
            for (size_t j = start; j < i; ++j) {
                size_t pad = (max_w - code_widths[j]) + 2;
                lines[j] = code_parts[j] + std::string(pad, ' ') + comment_parts[j];
            }
        }

        std::string result = join(lines, "\n");
        if (!result.ends_with("\n")) result += "\n";
        return result;
    }

    size_t align_config_file(const std::string& path)
    {
        if (!fs::exists(path)) {
            std::cerr << "Config file not found: " << path << std::endl;
            return 1;
        }
        std::string original = read_file(path);
        std::string aligned = align_lua_comments(original);
        size_t err = write_string_to_file(path, aligned);
        if (err == 0) std::cout << "'" << path << "' comments aligned successfully!" << std::endl;
        return err;
    }

    std::string generate_config_contents(const std::string& tier)
    {
        DetectedDefaults d = detect_project_defaults();
        std::ostringstream out;

        if (tier == "tiny") {
            out << "-- Minimal config generated by blmake!\n";
            out << "-- Add any extra Build fields as your project grows.\n\n";
            out << "Build = {\n";
            out << "    compiler = \"" << d.compiler << "\", -- e.g., \"g++\", \"clang++\", \"gcc\"\n";
            if (!d.src_dir.empty()) {
                out << "    src_dir = \"" << d.src_dir << "\", -- source directory\n";
            }
            out << "    files = " << format_lua_list(d.files) << ", -- e.g., {\"main.cpp\"} or {\"*.cpp\"}\n";
            out << "    output = \"" << d.project_name << "\", -- output binary name\n";
            out << "}\n";
            return align_lua_comments(out.str());
        }

        if (tier == "simple") {
            out << "-- Simple config generated by blmake!\n";
            out << "-- Any field can be omitted or left empty if unused.\n\n";
            out << "Build = {\n";
            out << "    compiler = \"" << d.compiler << "\", -- e.g., \"g++\", \"clang++\", \"gcc\"\n";
            out << "    std = \"" << d.std_ver << "\", -- language standard, e.g., \"c++20\", \"c17\"\n";
            if (!d.src_dir.empty()) {
                out << "    src_dir = \"" << d.src_dir << "\", -- source directory\n";
            }
            out << "    files = " << format_lua_list(d.files) << ", -- source files or globs, e.g., {\"*.cpp\"}\n";
            out << "    include_dirs = " << format_lua_list(d.include_dirs) << ", -- include paths (-I)\n";
            out << "    lib_dirs = {}, -- library search paths (-L)\n";
            out << "    libs = {}, -- libraries to link (-l), e.g., {\"m\", \"pthread\"}\n";
            out << "    warnings = {\"all\", \"extra\"}, -- compiler warnings (-W)\n";
            out << "    debugging = false, -- true adds \"-g\"\n";
            out << "    output = \"" << d.project_name << "\", -- output binary name\n";
            out << "    hooks = {}, -- e.g., {pre_build = \"scripts/pre_build.sh\"}\n";
            out << "}\n";
            return align_lua_comments(out.str());
        }

        if (tier == "build") {
            out << "-- Standard config generated by blmake!\n";
            out << "-- Any field can be omitted or left empty if unused.\n\n";
            out << "Build = {\n";
            out << "    compiler = \"" << d.compiler << "\", -- e.g., \"g++\", \"clang++\"\n";
            out << "    std = \"" << d.std_ver << "\", -- language standard, e.g., \"c++20\", \"c17\"\n";
            out << "    src_dir = \"" << d.src_dir << "\", -- source directory, e.g., \"src\"\n";
            out << "    out_dir = \"" << d.out_dir << "\", -- output directory, e.g., \"build\"\n";
            out << "    files = " << format_lua_list(d.files) << ", -- source files or globs, e.g., {\"*.cpp\"}\n";
            out << "    exclude = {}, -- files to exclude from globs, e.g., {\"test.cpp\"}\n";
            out << "    include_dirs = " << format_lua_list(d.include_dirs) << ", -- include paths (-I)\n";
            out << "    defines = {}, -- preprocessor macros (-D), e.g., {\"DEBUG\"}\n";
            out << "    lib_dirs = {}, -- library search paths (-L)\n";
            out << "    libs = {}, -- libraries to link (-l), e.g., {\"m\", \"pthread\"}\n";
            out << "    warnings = {\"all\", \"extra\"}, -- compiler warnings (-W)\n";
            out << "    flags = {}, -- extra compiler flags, e.g., {\"-fno-exceptions\"}\n";
            out << "    optimization = \"\", -- optimization level, e.g., \"-O2\", \"-Os\"\n";
            out << "    debugging = false, -- true adds \"-g\"\n";
            out << "    build_type = \"\", -- \"Debug\" or \"Release\"\n";
            out << "    output = \"" << d.project_name << "\", -- output binary name\n";
            out << "    hooks = {}, -- e.g., {pre_build = \"scripts/pre_build.sh\"}\n";
            out << "}\n\n";
            out << "-- Customize behavior below!\n";
            out << "--[[\n";
            out << "if Build.build_type == \"Debug\" then\n";
            out << "    Build.optimization = \"-O0\"\n";
            out << "    Build.debugging = true\n";
            out << "end\n";
            out << "]]\n";
            return align_lua_comments(out.str());
        }

        if (tier == "test") {
            out << "-- Test/debug config generated by blmake!\n";
            out << "-- Any field can be omitted or left empty if unused.\n\n";
            out << "Build = {\n";
            out << "    compiler = \"" << d.compiler << "\", -- e.g., \"g++\", \"clang++\"\n";
            out << "    std = \"" << d.std_ver << "\", -- language standard, e.g., \"c++20\"\n";
            out << "    src_dir = \"" << d.src_dir << "\", -- source directory, e.g., \"src\"\n";
            out << "    out_dir = \"" << d.out_dir << "\", -- output directory, e.g., \"build\"\n";
            out << "    files = " << format_lua_list(d.files) << ", -- source files or globs, e.g., {\"*.cpp\"}\n";
            out << "    exclude = {}, -- files to exclude, e.g., {\"main.cpp\"}\n";
            out << "    include_dirs = " << format_lua_list(d.include_dirs) << ", -- include paths (-I)\n";
            out << "    defines = {\"DEBUG\"}, -- preprocessor macros (-D)\n";
            out << "    lib_dirs = {}, -- library search paths (-L)\n";
            out << "    libs = {}, -- libraries to link (-l), e.g., {\"m\", \"pthread\"}\n";
            out << "    warnings = {\"all\", \"extra\"}, -- compiler warnings (-W)\n";
            out << "    flags = {}, -- extra compiler flags, e.g., {\"-fsanitize=address\"}\n";
            out << "    profiling = \"\", -- profiling options, e.g., \"-pg\"\n";
            out << "    optimization = \"-O0\", -- optimization level\n";
            out << "    debugging = true, -- true adds \"-g\"\n";
            out << "    output = \"test_runner\", -- output binary name\n";
            out << "    hooks = {}, -- e.g., {post_build = \"scripts/run_tests.sh\"}\n";
            out << "}\n";
            return align_lua_comments(out.str());
        }

        // Default: "full"
        out << "-- Full config generated by blmake!\n";
        out << "-- Any field can be omitted or left empty if unused.\n\n";
        out << "Build = {\n";
        out << "    compiler = \"" << d.compiler << "\", -- e.g., \"g++\", \"clang++\", \"gcc\", \"clang\"\n";
        out << "    std = \"" << d.std_ver << "\", -- language standard, e.g., \"c++20\", \"c17\"\n";
        out << "    src_dir = \"" << d.src_dir << "\", -- source directory, e.g., \"src\"\n";
        out << "    out_dir = \"" << d.out_dir << "\", -- output directory, e.g., \"build\"\n";
        out << "    output = \"" << d.project_name << "\", -- output binary name\n\n";
        out << "    files = " << format_lua_list(d.files) << ", -- source files or globs, e.g., {\"*.cpp\"}\n";
        out << "    exclude = {}, -- files to exclude from globs, e.g., {\"test.cpp\"}\n";
        out << "    include_dirs = " << format_lua_list(d.include_dirs) << ", -- include paths (-I)\n";
        out << "    defines = {}, -- preprocessor defines (-D), e.g., {\"DEBUG\"}\n\n";
        out << "    lib_dirs = {}, -- library search paths (-L)\n";
        out << "    libs = {}, -- libraries to link (-l), e.g., {\"m\", \"pthread\"}\n";
        out << "    linker_flags = {}, -- raw linker flags, e.g., {\"-Wl,-rpath,.\"}\n";
        out << "    framework_paths = {}, -- macOS framework search paths (-F)\n";
        out << "    frameworks = {}, -- macOS frameworks (-framework)\n\n";
        out << "    warnings = {\"all\", \"extra\"}, -- compiler warnings (-W)\n";
        out << "    flags = {}, -- extra compiler flags, e.g., {\"-fno-exceptions\"}\n";
        out << "    optimization = \"\", -- optimization level, e.g., \"-O2\", \"-Os\"\n";
        out << "    debugging = false, -- true adds \"-g\"\n";
        out << "    lto = false, -- true (or \"-flto\") enables link-time optimization\n";
        out << "    profiling = \"\", -- profiling options, e.g., \"-pg\"\n";
        out << "    build_type = \"\", -- \"Debug\" or \"Release\"\n\n";
        out << "    env_vars = {}, -- environment variables, e.g., {CC = \"gcc\", CXX = \"g++\"}\n";
        out << "    hooks = {}, -- e.g., {pre_build = \"scripts/pre.sh\", post_build = \"scripts/post.sh\"}\n";
        out << "    project_metadata = { -- optional metadata used by CMake/Premake generators\n";
        out << "        name = \"" << d.project_name << "\",\n";
        out << "        version = \"0.1.0\",\n";
        out << "        author = \"\",\n";
        out << "    },\n";
        out << "}\n\n";
        out << "-- Customize behavior below!\n";
        out << "--[[\n";
        out << "if Build.build_type == \"Debug\" then\n";
        out << "    Build.optimization = \"-O0\"\n";
        out << "    Build.debugging = true\n";
        out << "end\n";
        out << "]]\n";
        return align_lua_comments(out.str());
    }

    size_t write_config(const std::string& tier, bool force)
    {
        if (fs::exists("./blmake.lua") && !force) {
            std::cerr << "blmake.lua already exists. Pass --force (-f) to overwrite." << std::endl;
            return 1;
        }
        std::cout << "Generating " << tier << " config in blmake.lua..." << std::endl;
        std::string contents = generate_config_contents(tier);
        size_t err = write_string_to_file("./blmake.lua", contents);
        if (err == 0) std::cout << "blmake.lua generated successfully!" << std::endl;
        return err;
    }

    size_t handle_template_generation(int argc, char** argv)
    {
        bool force = false;
        std::string tier = "full";
        bool tier_set = false;

        for (int i = 2; i < argc; ++i) {
            std::string arg = argv[i];
            if (arg == "-f" || arg == "--force") {
                force = true;
            }
            else if (!tier_set) {
                tier = to_lower(arg);
                tier_set = true;
            }
        }

        if (tier == "premake" || tier == "cmake" ||
            tier == "compile_commands" || tier == "compdb") {
            return 2; // Requires loading blmake.lua first
        }

        if (tier != "full" && tier != "build" && tier != "simple" &&
            tier != "tiny" && tier != "test") {
            std::cerr << "Unknown template type '" << tier
                      << "'. Expected: full, build, simple, tiny, test, cmake, premake, or compile_commands."
                      << std::endl;
            return 1;
        }

        return write_config(tier, force);
    }
};

size_t check_for_gen_arg(int argc, char** argv)
{
    if (argc > 1) {
        std::string cmd = argv[1];
        if (cmd == "gen") {
            return Blmake::handle_template_generation(argc, argv);
        }
        if (cmd == "align") {
            std::string target = (argc > 2) ? argv[2] : "./blmake.lua";
            return Blmake::align_config_file(target);
        }
    }
    return 2;
}

size_t handle_cl_args(int argc, char** argv, const BuildConfig& cfg)
{
    std::string cmd = to_lower(argv[1]);
    if (cmd == "help" || cmd == "-h" || cmd == "--help") {
        print_help_menu();
        return 0;
    }
    else if (cmd == "build") {
        bool force = (argc > 2 && (std::string(argv[2]) == "-B" || std::string(argv[2]) == "--rebuild"));
        return static_cast<size_t>(execute_build(cfg, force));
    }
    else if (cmd == "rebuild" || cmd == "-b" || cmd == "--rebuild") {
        return static_cast<size_t>(execute_build(cfg, true));
    }
    else if (cmd == "run") {
        int rc = execute_build(cfg, false);
        if (rc != 0) return static_cast<size_t>(rc);
        std::vector<std::string> run_args;
        int start_idx = 2;
        if (argc > 2 && std::string(argv[2]) == "--") {
            start_idx = 3;
        }
        for (int i = start_idx; i < argc; ++i) {
            run_args.emplace_back(argv[i]);
        }
        return static_cast<size_t>(run_built_project(cfg, run_args));
    }
    else if (cmd == "clean") {
        return static_cast<size_t>(clean_project(cfg));
    }
    else if (cmd == "align") {
        std::string target = (argc > 2) ? argv[2] : "./blmake.lua";
        return Blmake::align_config_file(target);
    }
    else if (cmd == "watch") {
        if (argc > 2) {
            std::string sub = to_lower(argv[2]);
            if (sub == "clean") {
                clean_watcher_cache(cfg);
                std::cout << "Incremental build cache cleaned!" << std::endl;
                return 0;
            }
            if (sub == "off" || sub == "disable") {
                return Watcher::disable_watcher(cfg);
            }
        }
        return Watcher::enable_watcher(cfg);
    }
    else if (cmd == "gen" && argc > 2) {
        for (int i = 2; i < argc; ++i) {
            std::string sub = to_lower(argv[i]);
            if (sub == "-f" || sub == "--force") continue;
            if (sub == "premake") return Premake::handle_template_generation(cfg);
            if (sub == "cmake") return Cmake::handle_template_generation(cfg);
            if (sub == "compile_commands" || sub == "compdb") return CompileCommands::handle_generation(cfg);
        }
    }
    else if (cmd == "premake") {
        return Premake::handle_template_generation(cfg);
    }
    else if (cmd == "cmake") {
        return Cmake::handle_template_generation(cfg);
    }
    else if (cmd == "compile_commands" || cmd == "compdb") {
        return CompileCommands::handle_generation(cfg);
    }
    std::cerr << "Unknown command '" << argv[1] << "'. Run 'blmake help' for usage." << std::endl;
    return 1;
}

namespace Watcher
{
    size_t enable_watcher(const BuildConfig& cfg)
    {
        std::error_code ec;
        fs::path state_dir = cfg.watcher_dir();
        fs::create_directories(state_dir / "obj", ec);
        if (ec) {
            std::cerr << "Failed to create incremental build directory: " << ec.message() << std::endl;
            return 1;
        }
        std::cout << "Incremental builds enabled (" << state_dir.string() << "/)." << std::endl;
        return 0;
    }

    size_t disable_watcher(const BuildConfig& cfg)
    {
        std::error_code ec;
        fs::path state_dir = cfg.watcher_dir();
        fs::remove_all(state_dir, ec);
        if (ec) {
            std::cerr << "Failed to remove incremental build directory: " << ec.message() << std::endl;
            return 1;
        }
        std::cout << "Incremental builds disabled (" << state_dir.string() << "/ removed)." << std::endl;
        return 0;
    }
};
