#include "utils.hpp"

bool is_include(const std::string& line)
{
    static const std::regex pat("#include.*");
    return std::regex_match(line, pat);
}
