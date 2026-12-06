#include "utils.hpp"
#include "build.hpp"
#include "os.hpp"
#include "gen.hpp"

// Build with `make` (or self-host with `./blmake` once built)

int main(int argc, char** argv)
{
    // Check for commands that do not require an existing blmake.lua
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

    // Handle CLI subcommands (build, rebuild, run, clean, cmake, premake, compdb, watch)
    if (argc > 1) {
        size_t rc = handle_cl_args(argc, argv, cfg);
        return static_cast<int>(rc);
    }

    // Default command: build project
    return execute_build(cfg, false);
}
