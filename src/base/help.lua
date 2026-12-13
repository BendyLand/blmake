--
-- help.lua
-- User help, displayed on /help option.
-- Copyright (c) 2002-2013 Jess Perkins and the Premake project
--


	function premake.showhelp()

		-- display the basic usage
		printf("blmake %s — Unified C/C++ Build Tool & Multi-Backend Build Generator", _PREMAKE_VERSION)
		printf("Combines declarative blmake.lua & cmake-bns.toml configs with direct/incremental")
		printf("builds, CMake/Premake/LSP export, and native Make/Ninja/VS/Xcode project generation.")
		printf("")
		printf("Usage: blmake <subcommand> [options] [arguments]")
		printf("")
		printf("QUICK WORKFLOWS")
		printf("  blmake build                    Compile project (auto-detects Ninja/Make/CMake/VS/Xcode or direct)")
		printf("  blmake rebuild (-B)             Force a full clean recompile using the active build system")
		printf("  blmake run [-- args...]         Build (if needed) and run executable")
		printf("  blmake watch [clean|off]        Manage .blmake/ incremental object cache")
		printf("  blmake clean                    Remove built binaries and build caches")
		printf("  blmake gen [tier] [-f]          Generate blmake.lua (full, build, simple, tiny, test)")
		printf("  blmake align [file]             Align inline '--' comments in blmake.lua")
		printf("  blmake init [--blank|--import]  Guided $EDITOR wizard or existing build importer (TOML)")
		printf("  blmake edit                     Interactively edit blmake.lua or cmake-bns.toml")
		printf("  blmake cmake / premake / toml   Export CMakeLists.txt, premake5.lua, or cmake-bns.toml")
		printf("  blmake compdb (or clangd)       Generate compile_commands.json for LSP autocomplete")
		printf("  blmake gmake / ninja / vs2022   Generate native Makefiles, Ninja, VS, or Xcode projects")
		printf("  blmake [help] (-h, --help)      Show this help menu")
		printf("")

		-- filter all options by category.
		local categories = {}
		for option in premake.option.each() do
			local cat = "OPTIONS - General"
			if option.category then
				cat = "OPTIONS - " .. option.category;
			end

			if categories[cat] then
				table.insert(categories[cat], option)
			else
				categories[cat] = {option}
			end
		end

		-- display all options
		for k, options in spairs(categories) do
			printf(k)
			printf("")

			local length = 0
			for _, option in ipairs(options) do
				local trigger = option.trigger
				if (option.value) then trigger = trigger .. "=" .. option.value end
				if (#trigger > length) then length = #trigger end
			end

			for _, option in ipairs(options) do
				local trigger = option.trigger
				local description = option.description
				if (option.value) then trigger = trigger .. "=" .. option.value end
				if (option.allowed) then description = description .. "; one of:" end

				printf(" --%-" .. length .. "s %s", trigger, description)
				if (option.allowed) then
					local function compareValue(a, b)
						if type(a) == "function" then return false end
						if type(b) == "function" then return true end
						return a[1] < b[1]
					end
					table.sort(option.allowed, compareValue)

					for _, value in ipairs(option.allowed) do
						if type(value) ~= "function" then
							printf("     %-" .. length-1 .. "s %s", value[1], value[2])
						end
					end
					printf("")
				end
			end
			printf("")
		end

		-- display all actions
		printf("ACTIONS")
		printf("")
		for action in premake.action.each() do
			printf(" %-17s %s", action.trigger, action.description)
		end
		printf("")


		-- see more
		printf("See README.md or LICENSE.txt for full documentation (upstream Premake docs: https://premake.github.io)")

	end


