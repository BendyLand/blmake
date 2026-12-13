--
-- tests/base/test_blmake.lua
-- Automated tests for the unified blmake + cmake-bns pipeline:
-- C FNV-1a file hashing, declarative blmake.lua schema, direct in-memory
-- Premake backend generation (gmake/ninja), CMakeLists.txt/premake5.lua/TOML
-- exporters, deep-scan `blmake gen` tiers, comment alignment, and interactive edit.
--

	local suite = test.declare("base_blmake")
	local p = premake
	local bl = p.blmake
	local real_io_open = io.open
	local real_os_writefile_ifnotequal = os.writefile_ifnotequal

	local tmpRoot


	function suite.setup()
		io.open = real_io_open
		os.writefile_ifnotequal = real_os_writefile_ifnotequal
		p.api.reset()
		tmpRoot = path.join(os.getcwd(), ".tmp_blmake_test_" .. tostring(math.random(100000, 999999)))
		os.mkdir(tmpRoot)
	end


	function suite.teardown()
		if tmpRoot and os.isdir(tmpRoot) then
			os.rmdir(tmpRoot)
		end
	end


	function suite.host_fnv1aAndSetenvWorkNatively()
		test.isequal("cbf29ce484222325", string.fnv1a(""))
		test.isequal("a430d84680aabd0b", string.fnv1a("hello"))

		local fpath = path.join(tmpRoot, "sample.txt")
		io.writefile(fpath, "hello")
		test.isequal("a430d84680aabd0b", os.hashfile(fpath))
		test.isnil(os.hashfile(path.join(tmpRoot, "nonexistent.txt")))

		test.istrue(os.setenv("BLMAKE_UNIT_TEST_VAR", "unified_42"))
		test.isequal("unified_42", os.getenv("BLMAKE_UNIT_TEST_VAR"))
		os.setenv("BLMAKE_UNIT_TEST_VAR", nil)
	end


	function suite.schema_loadsAndNormalizesSingleTargetBlmakeLua()
		io.writefile(path.join(tmpRoot, "src/main.cpp"), "int main() { return 0; }\n")
		io.writefile(path.join(tmpRoot, "src/helper.cpp"), "int h() { return 1; }\n")
		io.writefile(path.join(tmpRoot, "src/old_test.cpp"), "int t() { return 2; }\n")

		local cfgFile = path.join(tmpRoot, "blmake.lua")
		io.writefile(cfgFile, [=[
Build = {
    compiler = "g++",
    std = "-std=20",
    src_dir = "src/",
    out_dir = "build/",
    output = "demo_bin",
    files = { "*.cpp" },
    exclude = { "old_*.cpp" },
    include_dirs = { "-Iinclude", "src" },
    defines = { "-DFOO=1", "BAR" },
    lib_dirs = { "-Lvendor/lib" },
    libs = { "-lpthread", "m" },
    warnings = { "-Wall", "extra" },
    optimization = "2",
    lto = true,
    debugging = true,
    env_vars = { MY_ENV = "abc" },
    hooks = { pre_build = "scripts/pre.sh", post_build = "scripts/post.sh" },
    project_metadata = { name = "DemoProj", version = "1.2.3" },
}
]=])

		test.istrue(bl.schema.isBlmakeScript(cfgFile))
		local cfg, err = bl.schema.loadConfig(cfgFile)
		test.isnil(err)
		test.isnotnil(cfg)
		test.isequal("DemoProj", cfg.name)
		test.isequal("1.2.3", cfg.version)
		test.isequal(1, #cfg.targets)

		local t = cfg.targets[1]
		test.isequal("c++20", t.stdVer)
		test.isequal("demo_bin", t.output)
		test.isequal({ "src/helper.cpp", "src/main.cpp" }, t.expandedSources)
		test.isequal({ "include", "src" }, t.includeDirs)
		test.isequal({ "FOO=1", "BAR" }, t.defines)
		test.isequal({ "vendor/lib" }, t.libDirs)
		test.isequal({ "pthread", "m" }, t.libs)
		test.isequal({ "all", "extra" }, t.warnings)
		test.isequal("-O2", t.optimization)
		test.isequal("-flto", t.lto)
		test.istrue(t.debugging)
	end


	function suite.pipeline_blmakeLuaDirectlyDrivesNativeGmakeBackend()
		io.writefile(path.join(tmpRoot, "include/math_util.hpp"), "#pragma once\nint add(int a, int b);\n")
		io.writefile(path.join(tmpRoot, "libs/math/math_util.cpp"), "#include \"math_util.hpp\"\nint add(int a, int b) { return a + b; }\n")
		io.writefile(path.join(tmpRoot, "src/main.cpp"), "#include \"math_util.hpp\"\nint main() { return add(1, 2) - 3; }\n")

		local cfgFile = path.join(tmpRoot, "blmake.lua")
		io.writefile(cfgFile, [=[
Build = {
    name = "UnifiedDemo",
    std = "c++20",
    targets = {
        {
            name = "math_util",
            type = "static_lib",
            files = { "libs/math/*.cpp" },
            public_includes = { "include" },
        },
        {
            name = "app",
            type = "exe",
            files = { "src/*.cpp" },
            libs = { "math_util" },
        },
    },
}
]=])

		local ok, err = p.init.runBackend("gmake", cfgFile)
		test.istrue(ok)
		test.isnil(err)
		test.istrue(os.isfile(path.join(tmpRoot, "build/Makefile")))
		test.isfalse(os.isfile(path.join(tmpRoot, "cmake-bns.toml")))
	end


	function suite.exporters_emitValidCmakePremakeAndTomlFromBlmakeLua()
		io.writefile(path.join(tmpRoot, "include/core.hpp"), "#pragma once\nint core_val();\n")
		io.writefile(path.join(tmpRoot, "core/core.cpp"), "#include \"core.hpp\"\nint core_val() { return 7; }\n")
		io.writefile(path.join(tmpRoot, "app/main.cpp"), "#include \"core.hpp\"\nint main() { return core_val() - 7; }\n")

		local cfgFile = path.join(tmpRoot, "blmake.lua")
		io.writefile(cfgFile, [=[
Build = {
    name = "ExportSuite",
    std = "c++20",
    warnings = { "all", "extra" },
    targets = {
        {
            name = "core",
            type = "static_lib",
            files = { "core/*.cpp" },
            public_includes = { "include" },
            public_defines = { "CORE_API=1" },
        },
        {
            name = "runner",
            type = "exe",
            files = { "app/*.cpp" },
            libs = { "core", "pthread" },
        },
    },
}
]=])

		-- 1. Export CMakeLists.txt
		local okCm, cmPath = bl.exportCmake({ workDir = tmpRoot, configPath = cfgFile })
		test.istrue(okCm)
		local cmText = io.readfile(cmPath)
		test.istrue(cmText:find("add_library(core STATIC", 1, true) ~= nil)
		test.istrue(cmText:find("add_executable(runner", 1, true) ~= nil)
		test.istrue(cmText:find("target_include_directories(core PUBLIC", 1, true) ~= nil)
		test.istrue(cmText:find("target_link_libraries(runner PRIVATE", 1, true) ~= nil)

		-- 2. Export premake5.lua and verify it bakes cleanly
		local okPm, pmPath = bl.exportPremake({ workDir = tmpRoot, configPath = cfgFile })
		test.istrue(okPm)
		p.api.reset()
		dofile(pmPath)
		p.oven.bake()
		p.container.validate(p.api.rootContainer())
		local wks = p.global.getWorkspace("ExportSuite")
		test.isnotnil(wks)

		-- 3. Export cmake-bns.toml and verify round-trip validation
		local okTm, tmPath = bl.exportToml({ workDir = tmpRoot, configPath = cfgFile, force = true })
		test.istrue(okTm)
		local loadedState = p.init.loadTomlState(tmPath)
		test.isnotnil(loadedState)
		test.isequal(2, #loadedState.step1.targets)
	end


	function suite.genAndAlign_deepScansExistingProjectIntoAlignedBlmakeLua()
		io.writefile(path.join(tmpRoot, "include/net.hpp"), "#pragma once\nvoid run_net();\n")
		io.writefile(path.join(tmpRoot, "src/main.cpp"), "#include <pthread.h>\n#include \"net.hpp\"\nint main() { return 0; }\n")

		local okGen, genPath = bl.writeBlmakeConfig("simple", { workDir = tmpRoot, force = true })
		test.istrue(okGen)
		local genText = io.readfile(genPath)
		test.istrue(genText:find('src_dir = "src"', 1, true) ~= nil)
		test.istrue(genText:find('"include"', 1, true) ~= nil)
		test.istrue(genText:find('"pthread"', 1, true) ~= nil)

		-- Verify comment aligner preserves `--` inside strings while aligning trailing comments
		local unaligned = 'Build = {\n    a = "foo -- not comment", -- first\n    longer_key = "bar", -- second\n}\n'
		local aligned = bl.schema.alignComments(unaligned)
		local pos1 = aligned:find("-- first", 1, true)
		local nl = aligned:find("\n", pos1, true)
		local line1Col = pos1 - aligned:find("\n", 1, true)
		local pos2 = aligned:find("-- second", 1, true)
		local line2Col = pos2 - nl
		test.isequal(line1Col, line2Col)
	end


	function suite.edit_interactivelyUpdatesBlmakeLua()
		io.writefile(path.join(tmpRoot, "src/main.cpp"), "int main() { return 0; }\n")
		local cfgFile = path.join(tmpRoot, "blmake.lua")
		io.writefile(cfgFile, [=[
Build = {
    std = "c++17",
    src_dir = "src",
    files = { "main.cpp" },
    output = "edit_me",
}
]=])

		-- Menu sequence: [5] Dependencies -> [+pthread] -> Enter x4 -> [s] Save & finish
		local answers = { "5", "+pthread", "", "", "", "", "s" }
		local idx = 0
		local okEdit = p.init.edit.runEdit({
			workDir           = tmpRoot,
			configPath        = cfgFile,
			skipBackendPrompt = true,
			promptReader      = function()
				idx = idx + 1
				return answers[idx] or "s"
			end,
		})
		test.istrue(okEdit)

		local reloaded, err = bl.schema.loadConfig(cfgFile)
		test.isnil(err)
		test.istrue(table.contains(reloaded.targets[1].libs, "pthread"))
	end


	function suite.cli_noArgsDefaultsToHelpMenu()
		local prevAction = _ACTION
		local prevHelp = _OPTIONS["help"]

		_ACTION = nil
		_OPTIONS["help"] = nil
		p.main.prepareAction()

		test.isnil(_ACTION)
		test.isnotnil(_OPTIONS["help"])

		_OPTIONS["help"] = prevHelp
		p.action.set(prevAction)
	end


	function suite.smartBuild_detectsNinjaAndDoesNotGenerateMakefiles()
		io.writefile(path.join(tmpRoot, "src/main.cpp"), "int main() { return 0; }\n")
		local tomlPath = path.join(tmpRoot, "blmake.toml")
		io.writefile(tomlPath, [=[
[workspace]
name = "NinjaSmart"
build_dir = "build"
modes = ["debug", "release"]
archs = ["x86_64"]

[[targets]]
name = "app"
type = "exe"
lang = "c++20"
sources = ["src/*.cpp"]
]=])

		-- 1. Generate Ninja build files (`blmake ninja`)
		local okNinja, errNinja = p.init.runBackend("ninja", tomlPath)
		test.istrue(okNinja)
		test.isnil(errNinja)
		test.istrue(os.isfile(path.join(tmpRoot, "build/build.ninja")))
		test.isfalse(os.isfile(path.join(tmpRoot, "build/Makefile")))

		-- 2. `blmake build` must auto-detect Ninja (never generating build/Makefile)
		local capturedCmd = nil
		local okBuild = p.init.buildAndRunProject({
			workDir = tmpRoot,
			commandRunner = function(cmd)
				capturedCmd = cmd
				return true
			end,
		})
		test.istrue(okBuild)
		test.isfalse(os.isfile(path.join(tmpRoot, "build/Makefile")))
		test.istrue(capturedCmd ~= nil and capturedCmd:find("ninja -C", 1, true) ~= nil)
		test.istrue(capturedCmd:find("Debug_x86_64", 1, true) ~= nil)

		-- 3. `blmake build --mode=release --target=app` selects exact Ninja target+mode key
		capturedCmd = nil
		local okRel = p.init.buildAndRunProject({
			workDir = tmpRoot,
			mode    = "release",
			target  = "app",
			commandRunner = function(cmd)
				capturedCmd = cmd
				return true
			end,
		})
		test.istrue(okRel)
		test.istrue(capturedCmd ~= nil and capturedCmd:find("app_Release_x86_64", 1, true) ~= nil)

		-- 4. `blmake rebuild` cleans and rebuilds with Ninja
		capturedCmd = nil
		local okReb = p.init.buildAndRunProject({
			workDir      = tmpRoot,
			forceRebuild = true,
			commandRunner = function(cmd)
				capturedCmd = cmd
				return true
			end,
		})
		test.istrue(okReb)
		test.istrue(capturedCmd ~= nil and capturedCmd:find("-t clean && ", 1, true) ~= nil)
		test.istrue(capturedCmd:find("Debug_x86_64", 1, true) ~= nil)
	end


	function suite.smartBuild_switchesCleanlyBetweenGmakeNinjaAndCompdb()
		io.writefile(path.join(tmpRoot, "src/main.cpp"), "int main() { return 0; }\n")
		local tomlPath = path.join(tmpRoot, "blmake.toml")
		io.writefile(tomlPath, [=[
[workspace]
name = "SwitchSuite"
build_dir = "build"
modes = ["debug", "release"]
archs = ["x86_64"]

[[targets]]
name = "app"
type = "exe"
lang = "c++20"
sources = ["src/*.cpp"]
]=])

		-- Start with gmake -> Switch to ninja (both Makefile and build.ninja now exist in build/)
		test.istrue(p.init.runBackend("gmake", tomlPath))
		test.istrue(os.isfile(path.join(tmpRoot, "build/Makefile")))
		test.istrue(p.init.runBackend("ninja", tomlPath))
		test.istrue(os.isfile(path.join(tmpRoot, "build/build.ninja")))

		-- Exporting compile_commands.json (`blmake compdb`) must NOT clobber active Ninja backend
		test.istrue(p.init.runBackend("compilecommands", tomlPath))

		local capturedCmd = nil
		test.istrue(p.init.buildAndRunProject({
			workDir = tmpRoot,
			commandRunner = function(cmd) capturedCmd = cmd; return true end,
		}))
		test.istrue(capturedCmd ~= nil and capturedCmd:find("ninja -C", 1, true) ~= nil)

		-- Also works if `.blmake-backend` marker was absent (pre-existing Ninja build files)
		os.remove(path.join(tmpRoot, "build/.blmake-backend"))
		os.remove(path.join(tmpRoot, "build/Makefile"))
		capturedCmd = nil
		test.istrue(p.init.buildAndRunProject({
			workDir = tmpRoot,
			commandRunner = function(cmd) capturedCmd = cmd; return true end,
		}))
		test.istrue(capturedCmd ~= nil and capturedCmd:find("ninja -C", 1, true) ~= nil)

		-- Switching back to gmake (`blmake gmake`) switches `blmake build` back to Make
		test.istrue(p.init.runBackend("gmake", tomlPath))
		capturedCmd = nil
		test.istrue(p.init.buildAndRunProject({
			workDir = tmpRoot,
			commandRunner = function(cmd) capturedCmd = cmd; return true end,
		}))
		test.istrue(capturedCmd ~= nil and capturedCmd:find(" -C ", 1, true) ~= nil and capturedCmd:find("config=debug_x86_64", 1, true) ~= nil)
	end


	function suite.smartBuild_blmakeLuaDefersToGeneratedNinjaAndHonorsDirectFlag()
		io.writefile(path.join(tmpRoot, "src/main.cpp"), "int main() { return 0; }\n")
		local cfgFile = path.join(tmpRoot, "blmake.lua")
		io.writefile(cfgFile, [=[
Build = {
    std = "c++20",
    out_dir = "build",
    output = "app",
    files = { "src/main.cpp" },
}
]=])

		-- Even if `build/` contains a binary from direct compilation, no build system is detected yet
		io.writefile(path.join(tmpRoot, "build/app"), "binary")
		local cfg = bl.schema.loadConfig(cfgFile)
		test.istrue(bl.shouldUseDirectCompiler(cfg))

		-- Once `blmake ninja` generates `build/build.ninja`, `blmake build` defers to Ninja
		test.istrue(p.init.runBackend("ninja", cfgFile))
		cfg = bl.schema.loadConfig(cfgFile)
		test.isfalse(bl.shouldUseDirectCompiler(cfg))
		test.istrue(bl.shouldUseDirectCompiler(cfg, { direct = true }))

		local capturedCmd = nil
		test.istrue(p.init.buildAndRunProject({
			workDir = tmpRoot,
			commandRunner = function(cmd) capturedCmd = cmd; return true end,
		}))
		test.istrue(capturedCmd ~= nil and capturedCmd:find("ninja -C", 1, true) ~= nil)

		-- `blmake clean` removes generated `build/` so `blmake build` returns to direct mode
		bl.cleanWorkspace(tmpRoot)
		cfg = bl.schema.loadConfig(cfgFile)
		test.istrue(bl.shouldUseDirectCompiler(cfg))
	end


	function suite.smartBuild_detectsExternalCmakeStandaloneNinjaVsAndXcode()
		-- 1. Configured CMake + Ninja build directory (`CMakeCache.txt` + CMake `build.ninja`)
		local cmakeDir = path.join(tmpRoot, "ext_cmake")
		io.writefile(path.join(cmakeDir, "src/main.cpp"), "int main() { return 0; }\n")
		io.writefile(path.join(cmakeDir, "CMakeLists.txt"), "cmake_minimum_required(VERSION 3.16)\nproject(ExtCmake)\nadd_executable(app src/main.cpp)\n")
		io.writefile(path.join(cmakeDir, "build/CMakeCache.txt"), "CMAKE_GENERATOR:INTERNAL=Ninja\n")
		io.writefile(path.join(cmakeDir, "build/build.ninja"), "# CMAKE generated file: DO NOT EDIT!\n")

		local capturedCmd = nil
		test.istrue(p.init.buildAndRunProject({
			workDir      = cmakeDir,
			forceRebuild = true,
			commandRunner = function(cmd) capturedCmd = cmd; return true end,
		}))
		test.istrue(capturedCmd ~= nil and capturedCmd:find("cmake --build", 1, true) ~= nil)
		test.istrue(capturedCmd:find("--clean-first", 1, true) ~= nil)
		-- CMake's build.ninja was preserved, never overwritten by Premake
		test.istrue(io.readfile(path.join(cmakeDir, "build/build.ninja")):find("CMAKE generated file", 1, true) ~= nil)

		-- 2. Standalone / Meson `build.ninja` (not Premake-generated, no CMakeCache.txt)
		local mesonDir = path.join(tmpRoot, "ext_meson")
		io.writefile(path.join(mesonDir, "build/build.ninja"), "# This is the build file for project \"meson_demo\"\n")
		capturedCmd = nil
		test.istrue(p.init.buildAndRunProject({
			workDir = mesonDir,
			commandRunner = function(cmd) capturedCmd = cmd; return true end,
		}))
		test.istrue(capturedCmd ~= nil and capturedCmd:find("ninja -C", 1, true) ~= nil)
		test.isfalse(os.isfile(path.join(mesonDir, "build/Makefile")))

		-- 3. Visual Studio (`vs2022`) & Xcode (`xcode4`) detection and `rebuild` flags
		local ideDir = path.join(tmpRoot, "ide_proj")
		io.writefile(path.join(ideDir, "src/main.cpp"), "int main() { return 0; }\n")
		local ideToml = path.join(ideDir, "blmake.toml")
		io.writefile(ideToml, [=[
[workspace]
name = "IdeSuite"
build_dir = "build"
modes = ["debug", "release"]
archs = ["x86_64"]

[[targets]]
name = "app"
type = "exe"
lang = "c++20"
sources = ["src/*.cpp"]
]=])
		test.istrue(p.init.runBackend("vs2022", ideToml))
		capturedCmd = nil
		test.istrue(p.init.buildAndRunProject({
			workDir      = ideDir,
			forceRebuild = true,
			commandRunner = function(cmd) capturedCmd = cmd; return true end,
		}))
		test.istrue(capturedCmd ~= nil and capturedCmd:find("msbuild ", 1, true) ~= nil and capturedCmd:find("/t:Rebuild", 1, true) ~= nil)

		test.istrue(p.init.runBackend("xcode4", ideToml))
		capturedCmd = nil
		test.istrue(p.init.buildAndRunProject({
			workDir      = ideDir,
			forceRebuild = true,
			commandRunner = function(cmd) capturedCmd = cmd; return true end,
		}))
		test.istrue(capturedCmd ~= nil and capturedCmd:find("xcodebuild ", 1, true) ~= nil and capturedCmd:find("clean build", 1, true) ~= nil)
	end
