#include "build.hpp"

namespace fs = std::filesystem;

namespace {

const std::vector<const char*> kConfigTableNames = {
    "Build",
    "Full_build",
    "Simple_build",
    "Tiny_build",
    "Test_build",
    "Project",
};

void append_unique(std::vector<std::string>& dst, const std::vector<std::string>& src)
{
    for (const std::string& item : src) {
        if (item.empty()) continue;
        if (std::find(dst.begin(), dst.end(), item) == dst.end()) {
            dst.push_back(item);
        }
    }
}

void append_normalized(std::vector<std::string>& dst,
                       const std::vector<std::string>& src,
                       const std::string& prefix)
{
    for (const std::string& raw : src) {
        std::string cleaned = strip_prefix(raw, prefix);
        if (cleaned.empty()) continue;
        if (std::find(dst.begin(), dst.end(), cleaned) == dst.end()) {
            dst.push_back(cleaned);
        }
    }
}

std::string strip_trailing_slashes(std::string path)
{
    while (path.size() > 1 && (path.back() == '/' || path.back() == '\\')) {
        path.pop_back();
    }
    if (path == ".") return "";
    return path;
}

std::string normalize_optimization(const std::string& opt)
{
    if (opt.empty()) return "";
    if (opt.starts_with("-")) return opt;
    if (opt.starts_with("O") || opt.starts_with("o")) {
        return "-O" + opt.substr(1);
    }
    if (opt == "0" || opt == "1" || opt == "2" || opt == "3" ||
        opt == "s" || opt == "g" || opt == "z" || opt == "fast") {
        return "-O" + opt;
    }
    return opt;
}

std::string normalize_lto(lua_State* L)
{
    std::string result;
    lua_getfield(L, -1, "lto");
    if (lua_isboolean(L, -1)) {
        if (lua_toboolean(L, -1)) result = "-flto";
    }
    else if (lua_isstring(L, -1)) {
        std::string val = lua_tostring(L, -1);
        sanitize(val);
        std::string low = to_lower(val);
        if (low == "true" || low == "on") {
            result = "-flto";
        }
        else if (!low.empty() && low != "false" && low != "off") {
            result = val.starts_with("-") ? val : ("-f" + val);
        }
    }
    lua_pop(L, 1);
    return result;
}

bool is_excluded(const std::string& rel_path, const std::vector<std::string>& exclude)
{
    std::string filename = fs::path(rel_path).filename().string();
    for (const std::string& pat : exclude) {
        if (pat.empty()) continue;
        if (rel_path == pat || filename == pat ||
            wildcard_match(pat, rel_path) || wildcard_match(pat, filename)) {
            return true;
        }
    }
    return false;
}

std::vector<std::string> expand_files(const std::vector<std::string>& raw_files,
                                      const std::string& src_dir,
                                      const std::vector<std::string>& exclude)
{
    std::vector<std::string> resolved;
    fs::path base_dir = src_dir.empty() ? fs::path(".") : fs::path(src_dir);

    for (std::string entry : raw_files) {
        if (entry.empty()) continue;
        if (!src_dir.empty() && entry.starts_with(src_dir + "/")) {
            entry = entry.substr(src_dir.size() + 1);
        }

        bool has_glob = (entry.find('*') != std::string::npos ||
                         entry.find('?') != std::string::npos);
        if (!has_glob) {
            if (!is_excluded(entry, exclude)) {
                append_unique(resolved, {entry});
            }
            continue;
        }

        std::vector<std::string> matches;
        if (!fs::exists(base_dir) || !fs::is_directory(base_dir)) continue;

        bool recursive = (entry.find("**") != std::string::npos);
        if (recursive) {
            std::string file_pat = fs::path(entry).filename().string();
            for (auto it = fs::recursive_directory_iterator(base_dir);
                 it != fs::recursive_directory_iterator(); ++it) {
                std::string name = it->path().filename().string();
                if (it->is_directory()) {
                    if (name.starts_with(".") || name == "watcher" || name == "build" || name == "obj") {
                        it.disable_recursion_pending();
                    }
                    continue;
                }
                if (!it->is_regular_file()) continue;
                std::string rel = fs::relative(it->path(), base_dir).generic_string();
                if ((wildcard_match(entry, rel) || wildcard_match(file_pat, name)) &&
                    !is_excluded(rel, exclude)) {
                    matches.push_back(rel);
                }
            }
        }
        else {
            fs::path entry_path(entry);
            fs::path sub_dir = entry_path.parent_path();
            std::string file_pat = entry_path.filename().string();
            fs::path search_dir = sub_dir.empty() ? base_dir : (base_dir / sub_dir);
            if (fs::exists(search_dir) && fs::is_directory(search_dir)) {
                for (const auto& dir_entry : fs::directory_iterator(search_dir)) {
                    if (!dir_entry.is_regular_file()) continue;
                    std::string name = dir_entry.path().filename().string();
                    if (!wildcard_match(file_pat, name)) continue;
                    std::string rel = sub_dir.empty()
                        ? name
                        : (sub_dir / name).generic_string();
                    if (!is_excluded(rel, exclude)) {
                        matches.push_back(rel);
                    }
                }
            }
        }

        std::sort(matches.begin(), matches.end());
        append_unique(resolved, matches);
    }

    return resolved;
}

bool has_cpp_extension(const std::string& path)
{
    return ends_with_any(path, {".cpp", ".cc", ".cxx", ".c++", ".C", ".hpp", ".hh", ".hxx"});
}

void run_hook_script(const std::string& label, std::string script_path)
{
    if (script_path.empty()) return;
    if (!validate_script_ext(script_path)) {
        std::cerr << "Error: Invalid extension for " << label << " script: " << script_path << std::endl;
        return;
    }
    if (ensure_executable(script_path.c_str())) {
        std::cout << "Running " << label << " script: " << script_path << std::endl;
        std::pair<int, std::string> err = OS::run_command(script_path);
        check_error_fatal(err.first, "Error running " + label + " script: " + script_path);
        if (!err.second.empty()) {
            std::cout << err.second << std::endl;
        }
    }
}

void validate_compiler_or_exit(const std::string& compiler)
{
    if (!is_valid_compiler(compiler)) {
        std::cerr << "Error: Invalid compiler '" << compiler << "'." << std::endl;
        print_valid_compilers();
        exit(1);
    }
}

void append_prefixed_flags(std::string& cmd,
                           const std::vector<std::string>& items,
                           const std::string& prefix)
{
    for (const std::string& item : items) {
        if (!item.empty()) {
            cmd += " " + prefix + item;
        }
    }
}

std::string build_compile_flags(const BuildConfig& cfg)
{
    std::string flags;
    std::string std_f = cfg.std_flag();
    if (!std_f.empty()) flags += " " + std_f;
    append_prefixed_flags(flags, cfg.defines, "-D");
    for (const std::string& f : cfg.flags) {
        if (!f.empty()) flags += " " + f;
    }
    if (!cfg.optimization.empty()) flags += " " + cfg.optimization;
    if (!cfg.profiling.empty()) flags += " " + cfg.profiling;
    if (!cfg.lto.empty()) flags += " " + cfg.lto;
    append_prefixed_flags(flags, cfg.warnings, "-W");
    if (cfg.debugging) flags += " -g";
    append_prefixed_flags(flags, cfg.include_dirs, "-I");
    append_prefixed_flags(flags, cfg.framework_paths, "-F");
    return flags;
}

} // namespace

bool BuildConfig::is_cpp() const
{
    if (compiler.find("++") != std::string::npos) return true;
    for (const std::string& f : files) {
        if (has_cpp_extension(f)) return true;
    }
    return false;
}

std::string BuildConfig::project_name() const
{
    if (!metadata.name.empty()) return metadata.name;
    if (!output.empty()) return output;
    return "app";
}

std::string BuildConfig::project_version() const
{
    if (!metadata.version.empty()) return metadata.version;
    return "0.1.0";
}

std::string BuildConfig::std_flag() const
{
    if (std_ver.empty()) return "";
    if (std_ver.starts_with("-std=")) return std_ver;
    return "-std=" + std_ver;
}

std::string BuildConfig::cmake_standard() const
{
    if (std_ver.empty()) return "";
    std::string s = to_lower(strip_prefix(std_ver, "-std="));
    for (std::string_view pfx : {"gnu++", "c++", "gnu", "c"}) {
        if (s.starts_with(pfx)) {
            return to_uppercase(s.substr(pfx.size()));
        }
    }
    return to_uppercase(s);
}

std::string BuildConfig::premake_dialect() const
{
    if (std_ver.empty()) return "";
    std::string s = to_lower(strip_prefix(std_ver, "-std="));
    if (s.starts_with("c++") || s.starts_with("gnu++")) {
        return to_uppercase(s);
    }
    if (is_cpp() && std::all_of(s.begin(), s.end(), ::isdigit)) {
        return "C++" + s;
    }
    return to_uppercase(s);
}

std::vector<std::string> BuildConfig::source_paths() const
{
    std::vector<std::string> out;
    out.reserve(files.size());
    for (const std::string& f : files) {
        if (src_dir.empty() || f.starts_with(src_dir + "/")) {
            out.push_back(f);
        }
        else {
            out.push_back(src_dir + "/" + f);
        }
    }
    return out;
}

std::string BuildConfig::output_path() const
{
    if (output.empty()) return "";
    if (out_dir.empty()) return output;
    return out_dir + "/" + output;
}

std::string BuildConfig::watcher_dir() const
{
    if (src_dir.empty()) return "watcher";
    return src_dir + "/watcher";
}

std::string get_blmake_config_type(lua_State* L)
{
    for (const char* name : kConfigTableNames) {
        if (check_table(L, name)) {
            return name;
        }
    }
    std::cerr << "No valid config table found in blmake.lua (expected 'Build')." << std::endl;
    exit(1);
}

BuildConfig load_build_config(lua_State* L)
{
    BuildConfig cfg;
    cfg.table_name = get_blmake_config_type(L);
    lua_getglobal(L, cfg.table_name.c_str());

    cfg.compiler = get_lua_str(L, "compiler");
    cfg.std_ver = strip_prefix(get_lua_str(L, "std"), "-std=");
    cfg.src_dir = strip_trailing_slashes(get_lua_str(L, "src_dir"));
    cfg.out_dir = strip_trailing_slashes(get_lua_str(L, "out_dir"));
    cfg.output = get_lua_str(L, "output");

    // Exclusions and source files (with glob expansion)
    append_unique(cfg.exclude, get_lua_table(L, "exclude"));
    append_unique(cfg.exclude, get_lua_table(L, "exclude_files"));
    cfg.files = expand_files(get_lua_table(L, "files"), cfg.src_dir, cfg.exclude);

    // Include directories (primary: include_dirs, alias: includes)
    append_normalized(cfg.include_dirs, get_lua_table(L, "include_dirs"), "-I");
    append_normalized(cfg.include_dirs, get_lua_table(L, "includes"), "-I");

    // Preprocessor defines (primary: defines, alias: preproc_opts)
    append_normalized(cfg.defines, get_lua_table(L, "defines"), "-D");
    append_normalized(cfg.defines, get_lua_table(L, "preproc_opts"), "-D");

    // Library directories (primary: lib_dirs, alias: linker_opts)
    append_normalized(cfg.lib_dirs, get_lua_table(L, "lib_dirs"), "-L");
    append_normalized(cfg.lib_dirs, get_lua_table(L, "linker_opts"), "-L");

    // Linked libraries (primary: libs, alias: dependencies)
    append_normalized(cfg.libs, get_lua_table(L, "libs"), "-l");
    append_normalized(cfg.libs, get_lua_table(L, "dependencies"), "-l");

    // Raw linker flags (primary: linker_flags, alias: ldflags)
    append_unique(cfg.linker_flags, get_lua_table(L, "linker_flags"));
    append_unique(cfg.linker_flags, get_lua_table(L, "ldflags"));

    // macOS frameworks
    append_normalized(cfg.framework_paths, get_lua_table(L, "framework_paths"), "-F");
    append_normalized(cfg.frameworks, get_lua_table(L, "frameworks"), "-framework ");

    // Warnings (accept both "all" and "-Wall")
    append_normalized(cfg.warnings, get_lua_table(L, "warnings"), "-W");

    // Compiler flags + backwards compatibility with lang_exts / custom_flags / platform_opts
    append_unique(cfg.flags, get_lua_table(L, "flags"));
    append_unique(cfg.flags, get_lua_table(L, "compiler_flags"));
    for (const std::string& ext : get_lua_table(L, "lang_exts")) {
        if (ext.starts_with("-std=")) {
            if (cfg.std_ver.empty()) cfg.std_ver = ext.substr(5);
        }
        else {
            append_unique(cfg.flags, {ext});
        }
    }
    append_unique(cfg.flags, get_lua_table(L, "custom_flags"));
    append_unique(cfg.flags, get_lua_table(L, "platform_opts"));

    cfg.optimization = normalize_optimization(get_lua_str(L, "optimization"));
    cfg.lto = normalize_lto(L);
    cfg.profiling = get_lua_str(L, "profiling");
    cfg.build_type = get_lua_str(L, "build_type");

    lua_getfield(L, -1, "debugging");
    if (lua_isboolean(L, -1)) {
        cfg.debugging = lua_toboolean(L, -1);
    }
    lua_pop(L, 1);

    // Environment variables: env_vars = { CC = "gcc", ... }
    lua_getfield(L, -1, "env_vars");
    if (lua_istable(L, -1)) {
        lua_pushnil(L);
        while (lua_next(L, -2) != 0) {
            if (lua_isstring(L, -2) && lua_isstring(L, -1)) {
                std::string k = lua_tostring(L, -2);
                std::string v = lua_tostring(L, -1);
                sanitize(k);
                sanitize(v);
                if (!k.empty()) cfg.env_vars.emplace_back(k, v);
            }
            lua_pop(L, 1);
        }
    }
    lua_pop(L, 1);

    // Build hooks: hooks = { pre_build = "...", post_build = "..." }
    lua_getfield(L, -1, "hooks");
    if (lua_istable(L, -1)) {
        cfg.pre_build = get_lua_str(L, "pre_build");
        cfg.post_build = get_lua_str(L, "post_build");
    }
    lua_pop(L, 1);

    // Project metadata (nested project_metadata table or top-level name/version)
    cfg.metadata.name = get_lua_str(L, "name");
    cfg.metadata.version = get_lua_str(L, "version");
    lua_getfield(L, -1, "project_metadata");
    if (lua_istable(L, -1)) {
        std::string meta_name = get_lua_str(L, "name");
        std::string meta_ver = get_lua_str(L, "version");
        std::string meta_author = get_lua_str(L, "author");
        if (!meta_name.empty()) cfg.metadata.name = meta_name;
        if (!meta_ver.empty()) cfg.metadata.version = meta_ver;
        if (!meta_author.empty()) cfg.metadata.author = meta_author;
    }
    lua_pop(L, 1);

    lua_pop(L, 1); // Pop config table

    // Infer sensible default compiler if omitted
    if (cfg.compiler.empty()) {
        bool cpp = false;
        for (const std::string& f : cfg.files) {
            if (has_cpp_extension(f)) {
                cpp = true;
                break;
            }
        }
#if defined(OS_MACOS)
        cfg.compiler = cpp ? "clang++" : "clang";
#else
        cfg.compiler = cpp ? "g++" : "gcc";
#endif
    }

    // Normalize numeric-only std like "20" -> "c++20" or "17" -> "c17"
    if (!cfg.std_ver.empty() &&
        std::all_of(cfg.std_ver.begin(), cfg.std_ver.end(), ::isdigit)) {
        cfg.std_ver = (cfg.is_cpp() ? "c++" : "c") + cfg.std_ver;
    }

    return cfg;
}

void apply_env_vars(const BuildConfig& cfg)
{
    for (const auto& [key, val] : cfg.env_vars) {
#if defined(OS_UNIX_LIKE)
        setenv(key.c_str(), val.c_str(), 1);
#elif defined(OS_WINDOWS)
        _putenv_s(key.c_str(), val.c_str());
#endif
    }
}

void ensure_output_dir(const BuildConfig& cfg)
{
    if (!cfg.out_dir.empty()) {
        fs::create_directories(cfg.out_dir);
    }
}

void run_pre_build_script(const BuildConfig& cfg)
{
    run_hook_script("pre-build", cfg.pre_build);
}

void run_post_build_script(const BuildConfig& cfg)
{
    run_hook_script("post-build", cfg.post_build);
}

std::string construct_build_command(const BuildConfig& cfg)
{
    validate_compiler_or_exit(cfg.compiler);

    std::string cmd = cfg.compiler;
    cmd += build_compile_flags(cfg);

    for (const std::string& src : cfg.source_paths()) {
        cmd += " " + src;
    }

    append_prefixed_flags(cmd, cfg.lib_dirs, "-L");
    append_prefixed_flags(cmd, cfg.libs, "-l");
    for (const std::string& lf : cfg.linker_flags) {
        if (!lf.empty()) cmd += " " + lf;
    }
    append_prefixed_flags(cmd, cfg.frameworks, "-framework ");

    std::string out = cfg.output_path();
    if (!out.empty()) {
        cmd += " -o " + out;
    }
    return cmd;
}

std::vector<std::string> construct_incremental_build_commands(const BuildConfig& cfg)
{
    validate_compiler_or_exit(cfg.compiler);

    std::vector<std::string> result;
    std::vector<std::string> all_files = cfg.source_paths();
    if (all_files.empty()) return result;

    std::string watch_dir = cfg.watcher_dir();
    std::string target_dir = cfg.src_dir.empty() ? "." : cfg.src_dir;
    std::string watcher_cmd = watch_dir + "/watcher " + target_dir;
    OS::run_command(watcher_cmd);

    std::string recompile_contents = read_file(watch_dir + "/recompile_list.txt");
    std::string joined_all = join(all_files, " ");
    std::string filtered = filter_files(joined_all, recompile_contents);
    std::vector<std::string> changed_files = filter_file_list(split(filtered, " "));
    if (changed_files.empty()) return result;

    std::string compile_prefix = cfg.compiler + build_compile_flags(cfg) + " -c ";
    for (const std::string& file : changed_files) {
        std::string obj = file.substr(0, file.find_last_of('.')) + ".o";
        result.push_back(compile_prefix + file + " -o " + obj);
    }

    std::string link_cmd = cfg.compiler;
    if (!cfg.optimization.empty()) link_cmd += " " + cfg.optimization;
    if (!cfg.profiling.empty()) link_cmd += " " + cfg.profiling;
    if (!cfg.lto.empty()) link_cmd += " " + cfg.lto;

    for (const std::string& file : all_files) {
        std::string obj = file.substr(0, file.find_last_of('.')) + ".o";
        link_cmd += " " + obj;
    }

    append_prefixed_flags(link_cmd, cfg.lib_dirs, "-L");
    append_prefixed_flags(link_cmd, cfg.libs, "-l");
    for (const std::string& lf : cfg.linker_flags) {
        if (!lf.empty()) link_cmd += " " + lf;
    }
    append_prefixed_flags(link_cmd, cfg.framework_paths, "-F");
    append_prefixed_flags(link_cmd, cfg.frameworks, "-framework ");

    std::string out = cfg.output_path();
    if (!out.empty()) {
        link_cmd += " -o " + out;
    }
    result.push_back(link_cmd);
    return result;
}

std::string handle_command_construction(lua_State* L)
{
    return construct_build_command(load_build_config(L));
}

std::vector<std::string> handle_incremental_command_construction(lua_State* L)
{
    return construct_incremental_build_commands(load_build_config(L));
}

void clean_prev_json(const BuildConfig& cfg)
{
    std::string path = cfg.watcher_dir() + "/prev.json";
    write_string_to_file(path, "{}");
    std::cout << "prev.json cleaned successfully!" << std::endl;
}
