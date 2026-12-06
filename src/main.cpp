#include "utils.hpp"
#include "build.hpp"
#include "os.hpp"
#include "gen.hpp"

// To compile on Linux/WSL:
// g++ -std=c++20 -I/usr/include/lua5.3 src/main.cpp src/utils.cpp src/build.cpp src/os.cpp src/gen.cpp -llua5.3 -o blmake

#if OS_UNIX_LIKE_DEFINED
namespace fs = std::filesystem;
#endif

int main(int argc, char** argv)
{
    // Check for help or template generation before loading blmake.lua
    if (argc > 1) {
        std::string first_arg = argv[1];
        if (first_arg == "help" || first_arg == "-h" || first_arg == "--help") {
            print_help_menu();
            return 0;
        }
        size_t err = check_for_gen_arg(argc, argv);
        switch (err) {
        case 0:
            return 0;
        case 1:
            std::cerr << "Error generating template." << std::endl;
            return 1;
        // cases 2+ fall through to config-dependent commands
        }
    }

    // Create new Lua state and evaluate blmake.lua
    lua_State* L = luaL_newstate();
    luaL_openlibs(L);

    if (luaL_loadfile(L, "blmake.lua") != LUA_OK || lua_pcall(L, 0, 0, 0)) {
        std::cerr << "Failed to load config: " << lua_tostring(L, -1) << std::endl;
        lua_close(L);
        return 1;
    }

    BuildConfig cfg = load_build_config(L);
    lua_close(L);

    // Check for config-dependent command line args (cmake, premake, watch, etc.)
    if (argc > 1) {
        size_t err = handle_cl_args(argc, argv, cfg);
        check_error_fatal((int)err, "Error handling command line arguments.");
        return 0;
    }

    // Apply environment variables and run pre-build hook
    apply_env_vars(cfg);
    if (!cfg.pre_build.empty()) run_pre_build_script(cfg);
    ensure_output_dir(cfg);

    // Construct and run compilation command(s)
#if OS_UNIX_LIKE_DEFINED
    if (fs::is_directory(cfg.watcher_dir())) {
        std::vector<std::string> commands = construct_incremental_build_commands(cfg);
        if (!commands.empty()) {
            std::cout << "Running commands:" << std::endl;
            for (const std::string& command : commands) {
                std::cout << command << std::endl << std::endl;
            }
            for (std::string command : commands) {
                std::pair<int, std::string> err = OS::run_command(command);
                if (check_error_passive(err.first, err.second)) return 1;
                if (!err.second.empty()) std::cout << err.second << std::endl;
            }
            std::cout << "Compiled successfully!\n" << std::endl;
        }
        else {
            std::cout << "No changes detected. Recompilation not necessary." << std::endl;
        }
    }
    else {
        std::string command = construct_build_command(cfg);
        std::cout << command << std::endl << std::endl;
        std::pair<int, std::string> err = OS::run_command(command);
        if (check_error_passive(err.first, err.second)) return 1;
        if (!err.second.empty()) std::cout << err.second << std::endl;
        std::cout << "Compiled successfully!\n" << std::endl;
    }
#else
    size_t err = Premake::handle_template_generation(cfg);
    check_error_fatal((int)err, "Error generating Premake file.");
#endif

    // Handle post-build hook
    if (!cfg.post_build.empty()) run_post_build_script(cfg);

    return 0;
}
