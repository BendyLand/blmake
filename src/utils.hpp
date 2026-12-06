#pragma once

#include <lua.hpp>
#include <iostream>
#include <vector>
#include <fstream>
#include <string>
#include <sstream>
#include <cstdlib>
#include <unistd.h>
#include <sys/stat.h>
#include "os.hpp"

bool check_table(lua_State* L, const char* tableName);
std::string get_lua_str(lua_State* L, const std::string& field);
std::vector<std::string> get_lua_table(lua_State* L, const std::string& field);

std::string join(std::vector<std::string> vec, std::string delim);
bool wildcard_match(const std::string& pattern, const std::string& text);
std::string strip_prefix(const std::string& str, const std::string& prefix);
void sanitize(std::string& original);
void ltrim(std::string& original, std::string cutset);
void rtrim(std::string& original, std::string cutset);
void trim(std::string& original, std::string cutset);
std::vector<std::string> split(std::string& original, const std::string& delim);
std::vector<std::string> chars(std::string original);
bool starts_with_any(std::string str, std::vector<std::string> items);
bool ends_with_any(std::string str, std::vector<std::string> items);
std::string to_lower(std::string str);
std::string to_lowercase(const std::string& str);
std::string to_uppercase(const std::string& str);

bool is_valid_compiler(std::string compiler);
void print_valid_compilers();
void print_help_menu();
bool ensure_executable(const char* scriptPath);
bool validate_script_ext(std::string& path);

std::string read_file(std::string path);
std::string filter_files(std::string files, std::string check);
std::vector<std::string> filter_file_list(const std::vector<std::string>& vec);
size_t write_string_to_file(const std::string& destFilePath, const std::string& contents);
size_t write_binary_data_to_file(const std::string& destFilePath, const unsigned char contents[], size_t size);

void check_error_fatal(int err, std::string message);
int check_error_passive(int err, std::string message);
