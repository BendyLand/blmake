#include <iostream>
#include "math_core.hpp"

int main(int argc, char** argv) {
    std::cout << "[" << math_core::banner() << "] 20 + 22 = " << math_core::sum(20, 22) << "\n";
    for (int i = 1; i < argc; ++i) {
        std::cout << "arg[" << i << "] = " << argv[i] << "\n";
    }
    return 0;
}
