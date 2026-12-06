#include "utils.hpp"

std::string to_uppercase(const std::string& str)
{
    std::string result;
    result.reserve(str.size());
    for (char c : str) {
        result += static_cast<char>(toupper(static_cast<unsigned char>(c)));
    }
    return result;
}

std::string to_lowercase(const std::string& str)
{
    std::string result;
    result.reserve(str.size());
    for (char c : str) {
        result += static_cast<char>(tolower(static_cast<unsigned char>(c)));
    }
    return result;
}

std::string to_lower(std::string str)
{
    return to_lowercase(str);
}

std::string get_lua_str(lua_State* L, const std::string& field)
{
    std::string result;
    lua_getfield(L, -1, field.c_str());
    if (lua_isstring(L, -1)) {
        std::string value = lua_tostring(L, -1);
        sanitize(value);
        result = value;
    }
    lua_pop(L, 1);
    return result;
}

std::vector<std::string> get_lua_table(lua_State* L, const std::string& field)
{
    std::vector<std::string> result;
    lua_getfield(L, -1, field.c_str());
    if (lua_istable(L, -1)) {
        lua_pushnil(L);
        while (lua_next(L, -2) != 0) {
            if (lua_isstring(L, -1)) {
                std::string temp = lua_tostring(L, -1);
                sanitize(temp);
                result.emplace_back(temp);
            }
            lua_pop(L, 1); // Pop value, keep key for next iteration
        }
    }
    lua_pop(L, 1);
    return result;
}

int check_error_passive(int err, std::string message)
{
    if (err) {
        std::cerr << message << std::endl;
    }
    return err;
}

void check_error_fatal(int err, std::string message)
{
    if (err) {
        std::cerr << message << std::endl;
        exit(EXIT_FAILURE);
    }
}

std::string filter_files(std::string files, std::string check)
{
    std::vector<std::string> originals = split(files, " ");
    std::vector<std::string> check_files = split(check, "\n");
    std::vector<std::string> result;
    result.reserve(originals.size());
    for (const std::string& original : originals) {
        for (const std::string& changed : check_files) {
            if (original == changed) result.emplace_back(original);
        }
    }
    return join(result, " ");
}

std::string read_file(std::string path)
{
    std::ifstream t(path);
    std::stringstream buffer;
    buffer << t.rdbuf();
    return buffer.str();
}

bool validate_script_ext(std::string& path)
{
    std::vector<std::string> valid_exts = {".sh", ".ps1", ".rb", ".py", ".lua"};
    sanitize(path);
    return ends_with_any(path, valid_exts);
}

bool ensure_executable(const char* scriptPath)
{
#if defined(OS_UNIX_LIKE)
    if (access(scriptPath, X_OK) == 0) {
        return true;
    }
    if (chmod(scriptPath, S_IRWXU) == 0) {
        return true;
    }
    std::cerr << "Failed to make the script executable: " << scriptPath << std::endl;
    return false;
#else
    (void)scriptPath;
    std::cout << "Windows command execution not yet supported." << std::endl;
    return false;
#endif
}

bool wildcard_match(const std::string& pattern, const std::string& text)
{
    size_t p = 0, t = 0;
    size_t star_idx = std::string::npos, match_idx = 0;
    while (t < text.size()) {
        if (p < pattern.size() && (pattern[p] == '?' || pattern[p] == text[t])) {
            ++p;
            ++t;
        }
        else if (p < pattern.size() && pattern[p] == '*') {
            star_idx = p++;
            match_idx = t;
        }
        else if (star_idx != std::string::npos) {
            p = star_idx + 1;
            t = ++match_idx;
        }
        else {
            return false;
        }
    }
    while (p < pattern.size() && pattern[p] == '*') {
        ++p;
    }
    return p == pattern.size();
}

std::string strip_prefix(const std::string& str, const std::string& prefix)
{
    if (!prefix.empty() && str.starts_with(prefix)) {
        std::string out = str.substr(prefix.size());
        trim(out, " ");
        return out;
    }
    return str;
}

size_t write_string_to_file(const std::string& destFilePath, const std::string& contents)
{
    std::ofstream newFile(destFilePath);
    if (!newFile.is_open()) {
        std::cerr << "Error creating file: " << destFilePath << std::endl;
        return 1;
    }
    newFile << contents;
    newFile.close();
    return 0;
}

size_t write_binary_data_to_file(const std::string& destFilePath, const unsigned char contents[], size_t size)
{
    std::ofstream newFile(destFilePath, std::ios::binary);
    if (!newFile.is_open()) {
        std::cerr << "Error creating file: " << destFilePath << std::endl;
        return 1;
    }
    newFile.write(reinterpret_cast<const char*>(contents), static_cast<std::streamsize>(size));
    newFile.close();
    return 0;
}

bool starts_with_any(std::string str, std::vector<std::string> items)
{
    for (const std::string& item : items) {
        if (str.starts_with(item)) return true;
    }
    return false;
}

bool ends_with_any(std::string str, std::vector<std::string> items)
{
    for (const std::string& item : items) {
        if (str.ends_with(item)) return true;
    }
    return false;
}

std::vector<std::string> chars(std::string original)
{
    std::vector<std::string> result;
    result.reserve(original.size());
    for (char c : original) {
        result.emplace_back(1, c);
    }
    return result;
}

std::vector<std::string> split(std::string& original, const std::string& delim)
{
    std::vector<std::string> result;
    if (delim.empty()) return chars(original);
    if (original.empty()) {
        result.emplace_back("");
        return result;
    }
    size_t start = 0;
    size_t pos = original.find(delim);
    while (pos != std::string::npos) {
        result.emplace_back(original.substr(start, pos - start));
        start = pos + delim.size();
        pos = original.find(delim, start);
    }
    result.emplace_back(original.substr(start));
    return result;
}

void ltrim(std::string& original, std::string cutset)
{
    std::vector<std::string> cut_chars = split(cutset, "");
    while (!original.empty() && starts_with_any(original, cut_chars)) {
        original.erase(0, 1);
    }
}

void rtrim(std::string& original, std::string cutset)
{
    std::vector<std::string> cut_chars = split(cutset, "");
    while (!original.empty() && ends_with_any(original, cut_chars)) {
        original.erase(original.size() - 1, 1);
    }
}

void trim(std::string& original, std::string cutset)
{
    ltrim(original, cutset);
    rtrim(original, cutset);
}

bool check_table(lua_State* L, const char* tableName)
{
    lua_getglobal(L, tableName);
    bool isTable = lua_istable(L, -1);
    lua_pop(L, 1);
    return isTable;
}

std::string join(std::vector<std::string> vec, std::string delim)
{
    if (vec.empty()) return "";
    std::string result = vec[0];
    for (size_t i = 1; i < vec.size(); ++i) {
        result += delim + vec[i];
    }
    return result;
}

void sanitize(std::string& original)
{
    std::string sanitized;
    for (char c : original) {
        if (isalnum(static_cast<unsigned char>(c)) ||
            c == '.' || c == '/' || c == '\\' || c == '-' || c == '_' ||
            c == '+' || c == ' ' || c == '=' || c == ',' || c == ':' ||
            c == '*' || c == '?' || c == '~') {
            sanitized += c;
        }
    }
    trim(sanitized, " ");
    original = sanitized;
}

bool is_valid_compiler(std::string compiler)
{
    std::vector<std::string> valid_comps = {"gcc", "g++", "clang", "msvc", "tcc"};
    for (const std::string& comp : valid_comps) {
        if (compiler.find(comp) != std::string::npos) return true;
    }
    return false;
}

void print_valid_compilers()
{
    std::vector<std::string> valid_comps = {"gcc", "g++", "clang", "clang++", "msvc", "tcc"};
    std::cout << "Valid compilers:" << std::endl;
    for (const std::string& comp : valid_comps) {
        std::cout << "  " << comp << std::endl;
    }
}

void print_help_menu()
{
    std::cout << "\n"
        << "Welcome to the blmake help menu!\n\n"
        << "Usage:\n"
        << "  blmake                             Build project using blmake.lua\n"
        << "  blmake gen [type] [-f|--force]     Generate blmake.lua with auto-detected defaults\n"
        << "                                     Types: full (default), build, simple, tiny, test\n"
        << "  blmake [gen] cmake                 Generate CMakeLists.txt from blmake.lua\n"
        << "  blmake [gen] premake               Generate premake5.lua from blmake.lua\n"
        << "  blmake [gen] compile_commands      Generate compile_commands.json (alias: compdb)\n"
        << "  blmake align [file]                Align inline comments in blmake.lua\n"
        << "  blmake watch                       Generate incremental build watcher\n"
        << "  blmake watch clean                 Reset watcher state (prev.json)\n"
        << "  blmake help (-h, --help)           Show this help menu\n"
        << std::endl;
}

std::vector<std::string> filter_file_list(const std::vector<std::string>& vec)
{
    std::vector<std::string> result;
    for (const std::string& entry : vec) {
        for (char c : entry) {
            if (!isspace(static_cast<unsigned char>(c))) {
                result.emplace_back(entry);
                break;
            }
        }
    }
    return result;
}
