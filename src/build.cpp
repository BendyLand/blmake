#include "build.hpp"
#include <iomanip>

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
                    if (name.starts_with(".") || name == "build" || name == "obj") {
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

bool is_header_extension(const std::string& path)
{
    return ends_with_any(path, {".h", ".hpp", ".hh", ".hxx", ".inl"});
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

// 64-bit FNV-1a hashing for fast, zero-dependency incremental build tracking
uint64_t fnv1a_update(uint64_t hash, const char* data, size_t len)
{
    for (size_t i = 0; i < len; ++i) {
        hash ^= static_cast<unsigned char>(data[i]);
        hash *= 1099511628211ULL;
    }
    return hash;
}

std::string to_hex64(uint64_t val)
{
    std::ostringstream oss;
    oss << std::hex << std::setfill('0') << std::setw(16) << val;
    return oss.str();
}

std::string hash_string(const std::string& s)
{
    uint64_t h = fnv1a_update(14695981039346656037ULL, s.data(), s.size());
    return to_hex64(h);
}

std::string hash_file(const fs::path& p)
{
    std::ifstream in(p, std::ios::binary);
    if (!in.is_open()) return "";
    uint64_t h = 14695981039346656037ULL;
    char buf[8192];
    while (in.read(buf, sizeof(buf)) || in.gcount() > 0) {
        h = fnv1a_update(h, buf, static_cast<size_t>(in.gcount()));
    }
    return to_hex64(h);
}

std::string compute_headers_hash(const BuildConfig& cfg)
{
    std::vector<fs::path> roots;
    roots.push_back(cfg.src_dir.empty() ? fs::path(".") : fs::path(cfg.src_dir));
    for (const std::string& inc : cfg.include_dirs) {
        fs::path p(inc);
        if (!p.is_absolute()) roots.push_back(p);
    }

    std::vector<std::string> header_files;
    for (const fs::path& root : roots) {
        std::error_code ec;
        if (!fs::exists(root, ec) || !fs::is_directory(root, ec)) continue;
        for (auto it = fs::recursive_directory_iterator(root, ec);
             it != fs::recursive_directory_iterator(); it.increment(ec)) {
            if (ec) break;
            std::string name = it->path().filename().string();
            if (it->is_directory(ec)) {
                if (name.starts_with(".") || name == "build" || name == "obj") {
                    it.disable_recursion_pending();
                }
                continue;
            }
            if (it->is_regular_file(ec) && is_header_extension(name)) {
                header_files.push_back(it->path().lexically_normal().generic_string());
            }
        }
    }

    std::sort(header_files.begin(), header_files.end());
    header_files.erase(std::unique(header_files.begin(), header_files.end()), header_files.end());

    uint64_t combined = 14695981039346656037ULL;
    for (const std::string& hdr : header_files) {
        std::string entry = hdr + ":" + hash_file(hdr) + "\n";
        combined = fnv1a_update(combined, entry.data(), entry.size());
    }
    return to_hex64(combined);
}

using HashCache = std::unordered_map<std::string, std::string>;

HashCache load_hash_cache(const fs::path& cache_file)
{
    HashCache cache;
    std::ifstream in(cache_file);
    if (!in.is_open()) return cache;
    std::string line;
    while (std::getline(in, line)) {
        size_t tab = line.find('\t');
        if (tab != std::string::npos) {
            cache[line.substr(0, tab)] = line.substr(tab + 1);
        }
    }
    return cache;
}

void save_hash_cache(const fs::path& cache_file, const HashCache& cache)
{
    if (cache_file.has_parent_path()) {
        fs::create_directories(cache_file.parent_path());
    }
    std::vector<std::pair<std::string, std::string>> sorted(cache.begin(), cache.end());
    std::sort(sorted.begin(), sorted.end());
    std::ostringstream out;
    for (const auto& [k, v] : sorted) {
        out << k << "\t" << v << "\n";
    }
    write_string_to_file(cache_file.string(), out.str());
}

int run_incremental_build(const BuildConfig& cfg, bool force_rebuild)
{
    validate_compiler_or_exit(cfg.compiler);

    std::vector<std::string> all_files = cfg.source_paths();
    if (all_files.empty()) {
        std::cerr << "Error: No source files configured in blmake.lua." << std::endl;
        return 1;
    }

    fs::path state_dir = cfg.watcher_dir();
    fs::path obj_root = state_dir / "obj";
    fs::path cache_file = state_dir / "hashes.txt";

    if (force_rebuild) {
        clean_watcher_cache(cfg);
    }

    HashCache cache = load_hash_cache(cache_file);
    std::string compile_sig = hash_string(cfg.compiler + cfg.compile_flags());
    std::string headers_sig = compute_headers_hash(cfg);
    std::string link_sig = hash_string(cfg.compiler + cfg.link_flags() + " -> " + cfg.resolved_binary_path());

    bool global_changed = (cache["__compile_flags__"] != compile_sig) ||
                          (cache["__headers__"] != headers_sig);
    if (global_changed) {
        std::error_code ec;
        fs::remove_all(obj_root, ec);
        cache.clear();
        cache["__compile_flags__"] = compile_sig;
        cache["__headers__"] = headers_sig;
        save_hash_cache(cache_file, cache);
    }

    std::string compile_prefix = cfg.compiler + cfg.compile_flags() + " -c ";
    std::vector<std::tuple<std::string, std::string, std::string, std::string>> to_compile;

    for (const std::string& src : all_files) {
        std::string curr_hash = hash_file(src);
        if (curr_hash.empty()) {
            std::cerr << "Error: Source file not found: " << src << std::endl;
            return 1;
        }
        std::string obj = cfg.object_path_for(src);
        if (cache[src] != curr_hash || !fs::exists(obj)) {
            std::string cmd = compile_prefix + src + " -o " + obj;
            to_compile.emplace_back(src, obj, curr_hash, cmd);
        }
    }

    bool need_link = !to_compile.empty() ||
                     (cache["__link_flags__"] != link_sig) ||
                     !fs::exists(cfg.resolved_binary_path());

    if (!need_link) {
        std::cout << "No changes detected. Recompilation not necessary." << std::endl;
        return 0;
    }

    std::string link_cmd = cfg.compiler;
    for (const std::string& src : all_files) {
        link_cmd += " " + cfg.object_path_for(src);
    }
    link_cmd += cfg.link_flags();
    std::string out_path = cfg.output_path();
    if (!out_path.empty()) {
        link_cmd += " -o " + out_path;
    }

    std::cout << "Running commands:" << std::endl;
    for (const auto& [src, obj, hash, cmd] : to_compile) {
        std::cout << cmd << std::endl << std::endl;
    }
    std::cout << link_cmd << std::endl << std::endl;

    for (const auto& [src, obj, hash, cmd] : to_compile) {
        fs::path obj_p(obj);
        if (obj_p.has_parent_path()) {
            fs::create_directories(obj_p.parent_path());
        }
        std::string mutable_cmd = cmd;
        std::pair<int, std::string> err = OS::run_command(mutable_cmd);
        if (check_error_passive(err.first, err.second)) return 1;
        if (!err.second.empty()) std::cout << err.second << std::endl;

        cache[src] = hash;
        save_hash_cache(cache_file, cache);
    }

    std::pair<int, std::string> link_err = OS::run_command(link_cmd);
    if (check_error_passive(link_err.first, link_err.second)) return 1;
    if (!link_err.second.empty()) std::cout << link_err.second << std::endl;

    cache["__link_flags__"] = link_sig;
    save_hash_cache(cache_file, cache);

    std::cout << "Compiled successfully!\n" << std::endl;
    return 0;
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

std::string BuildConfig::compile_flags() const
{
    std::string out;
    std::string std_f = std_flag();
    if (!std_f.empty()) out += " " + std_f;
    append_prefixed_flags(out, defines, "-D");
    for (const std::string& f : flags) {
        if (!f.empty()) out += " " + f;
    }
    if (!optimization.empty()) out += " " + optimization;
    if (!profiling.empty()) out += " " + profiling;
    if (!lto.empty()) out += " " + lto;
    append_prefixed_flags(out, warnings, "-W");
    if (debugging) out += " -g";
    append_prefixed_flags(out, include_dirs, "-I");
    append_prefixed_flags(out, framework_paths, "-F");
    return out;
}

std::string BuildConfig::link_flags() const
{
    std::string out;
    if (!optimization.empty()) out += " " + optimization;
    if (!profiling.empty()) out += " " + profiling;
    if (!lto.empty()) out += " " + lto;
    append_prefixed_flags(out, lib_dirs, "-L");
    append_prefixed_flags(out, libs, "-l");
    for (const std::string& lf : linker_flags) {
        if (!lf.empty()) out += " " + lf;
    }
    append_prefixed_flags(out, framework_paths, "-F");
    append_prefixed_flags(out, frameworks, "-framework ");
    return out;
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

std::string BuildConfig::resolved_binary_path() const
{
    std::string out = output_path();
    if (!out.empty()) return out;
#if defined(OS_WINDOWS)
    return "a.exe";
#else
    return "a.out";
#endif
}

std::string BuildConfig::watcher_dir() const
{
    return ".blmake";
}

std::string BuildConfig::object_path_for(const std::string& source_path) const
{
    fs::path rel = fs::path(source_path).lexically_normal();
    fs::path sanitized;
    for (const fs::path& part : rel) {
        std::string s = part.string();
        if (s == "..") sanitized /= "__";
        else if (s != "." && !s.empty()) sanitized /= s;
    }
    sanitized.replace_extension(".o");
    return (fs::path(watcher_dir()) / "obj" / sanitized).generic_string();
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

    append_unique(cfg.exclude, get_lua_table(L, "exclude"));
    append_unique(cfg.exclude, get_lua_table(L, "exclude_files"));
    cfg.files = expand_files(get_lua_table(L, "files"), cfg.src_dir, cfg.exclude);

    append_normalized(cfg.include_dirs, get_lua_table(L, "include_dirs"), "-I");
    append_normalized(cfg.include_dirs, get_lua_table(L, "includes"), "-I");

    append_normalized(cfg.defines, get_lua_table(L, "defines"), "-D");
    append_normalized(cfg.defines, get_lua_table(L, "preproc_opts"), "-D");

    append_normalized(cfg.lib_dirs, get_lua_table(L, "lib_dirs"), "-L");
    append_normalized(cfg.lib_dirs, get_lua_table(L, "linker_opts"), "-L");

    append_normalized(cfg.libs, get_lua_table(L, "libs"), "-l");
    append_normalized(cfg.libs, get_lua_table(L, "dependencies"), "-l");

    append_unique(cfg.linker_flags, get_lua_table(L, "linker_flags"));
    append_unique(cfg.linker_flags, get_lua_table(L, "ldflags"));

    append_normalized(cfg.framework_paths, get_lua_table(L, "framework_paths"), "-F");
    append_normalized(cfg.frameworks, get_lua_table(L, "frameworks"), "-framework ");

    append_normalized(cfg.warnings, get_lua_table(L, "warnings"), "-W");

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

    lua_getfield(L, -1, "hooks");
    if (lua_istable(L, -1)) {
        cfg.pre_build = get_lua_str(L, "pre_build");
        cfg.post_build = get_lua_str(L, "post_build");
    }
    lua_pop(L, 1);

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
    cmd += cfg.compile_flags();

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

int execute_build(const BuildConfig& cfg, bool force_rebuild)
{
    apply_env_vars(cfg);
    if (!cfg.pre_build.empty()) run_pre_build_script(cfg);
    ensure_output_dir(cfg);

#if OS_UNIX_LIKE_DEFINED
    if (fs::is_directory(cfg.watcher_dir())) {
        int rc = run_incremental_build(cfg, force_rebuild);
        if (rc != 0) return rc;
    }
    else {
        if (cfg.source_paths().empty()) {
            std::cerr << "Error: No source files configured in blmake.lua." << std::endl;
            return 1;
        }
        std::string command = construct_build_command(cfg);
        std::cout << command << std::endl << std::endl;
        std::pair<int, std::string> err = OS::run_command(command);
        if (check_error_passive(err.first, err.second)) return 1;
        if (!err.second.empty()) std::cout << err.second << std::endl;
        std::cout << "Compiled successfully!\n" << std::endl;
    }
#else
    (void)force_rebuild;
    std::string command = construct_build_command(cfg);
    std::cout << command << std::endl << std::endl;
    std::pair<int, std::string> err = OS::run_command(command);
    if (check_error_passive(err.first, err.second)) return 1;
    if (!err.second.empty()) std::cout << err.second << std::endl;
    std::cout << "Compiled successfully!\n" << std::endl;
#endif

    if (!cfg.post_build.empty()) run_post_build_script(cfg);
    return 0;
}

int run_built_project(const BuildConfig& cfg, const std::vector<std::string>& args)
{
    std::string bin = cfg.resolved_binary_path();
#if defined(OS_UNIX_LIKE)
    if (bin.find('/') == std::string::npos) {
        bin = "./" + bin;
    }
#endif
    if (!fs::exists(bin)) {
        std::cerr << "Error: Built executable not found at '" << bin << "'." << std::endl;
        return 1;
    }
    return OS::run_interactive(bin, args);
}

void clean_watcher_cache(const BuildConfig& cfg)
{
    std::error_code ec;
    fs::path state_dir = cfg.watcher_dir();
    fs::remove(state_dir / "hashes.txt", ec);
    fs::remove_all(state_dir / "obj", ec);
    if (fs::is_directory(state_dir, ec)) {
        fs::create_directories(state_dir / "obj", ec);
    }
}

int clean_project(const BuildConfig& cfg)
{
    std::error_code ec;
    size_t removed_count = 0;

    std::string bin = cfg.resolved_binary_path();
    if (fs::exists(bin, ec)) {
        fs::remove(bin, ec);
        if (!ec) ++removed_count;
    }

    fs::path state_dir = cfg.watcher_dir();
    if (fs::exists(state_dir / "hashes.txt", ec)) {
        fs::remove(state_dir / "hashes.txt", ec);
        ++removed_count;
    }
    if (fs::exists(state_dir / "obj", ec)) {
        removed_count += static_cast<size_t>(fs::remove_all(state_dir / "obj", ec));
        if (fs::is_directory(state_dir, ec)) {
            fs::create_directories(state_dir / "obj", ec);
        }
    }

    for (const std::string& src : cfg.source_paths()) {
        fs::path stray_obj = fs::path(src);
        stray_obj.replace_extension(".o");
        if (fs::exists(stray_obj, ec)) {
            fs::remove(stray_obj, ec);
            ++removed_count;
        }
    }

    std::cout << "Cleaned build artifacts (" << removed_count << " item(s) removed)." << std::endl;
    return 0;
}
