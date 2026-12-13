--
-- actions/blmake/_blmake.lua
-- Unified CLI actions and pipeline glue connecting `blmake.lua`, `cmake-bns.toml`
-- / `blmake.toml`, direct/incremental compilation, `CMakeLists.txt` / `premake5.lua`
-- export, and all native Premake build-system backends (`gmake`, `ninja`, `vs2022`,
-- `xcode4`, `codelite`, `compilecommands`).
--

	local p = premake
	p.blmake = p.blmake or {}
	local bl = p.blmake
	local schema = bl.schema
	local cm     = bl.cmake
	local direct = bl.direct


	newoption {
		trigger     = "rebuild",
		description = "Force a full clean recompile (-B)"
	}

	newoption {
		trigger     = "direct",
		description = "Compile directly with blmake's zero-clutter compiler instead of generating Makefiles/Ninja"
	}


	bl.CONFIG_SEARCH_ORDER = {
		"blmake.lua",
		"blmake.toml",
		"cmake-bns.toml",
		"premake.toml",
		"cmake-bns.lua",
		"premake5.lua",
		"premake4.lua",
	}


---
-- Locate the active project configuration file in `workDir` (or `--file=FILE`).
---
	function bl.findProjectConfig(workDir)
		local explicitWorkDir = (workDir ~= nil and workDir ~= "")
		local cwd = path.getabsolute(os.getcwd())
		workDir = path.getabsolute(workDir or cwd)
		if _OPTIONS["file"] and _OPTIONS["file"] ~= "" then
			if not explicitWorkDir or path.normalize(workDir) == path.normalize(cwd) then
				local explicit = path.isabsolute(_OPTIONS["file"])
					and _OPTIONS["file"]
					or path.getabsolute(_OPTIONS["file"])
				if os.isfile(explicit) then
					return explicit
				end
				local relInWork = path.join(workDir, _OPTIONS["file"])
				if os.isfile(relInWork) then
					return relInWork
				end
				return explicit
			elseif not path.isabsolute(_OPTIONS["file"]) then
				local relInWork = path.join(workDir, _OPTIONS["file"])
				if os.isfile(relInWork) then
					return relInWork
				end
			end
		end

		for _, cand in ipairs(bl.CONFIG_SEARCH_ORDER) do
			local full = path.join(workDir, cand)
			if os.isfile(full) then
				return full
			end
		end
		return nil
	end


---
-- Apply a `blmake.lua` configuration directly into Premake's in-memory backend
-- containers so `gmake`, `ninja`, `vs2022`, `xcode4`, `codelite`, and
-- `compilecommands` work without writing any intermediate `.lua` or `.toml` file!
---
	function bl.applyToBackend(scriptPath)
		local state, cfgOrErr = schema.loadState(scriptPath)
		if not state then
			io.stderr:write(tostring(cfgOrErr) .. "\n")
			return false
		end
		return p.init.applyStateToBackend(state, scriptPath)
	end


---
-- Load canonical project state (and optional `BlmakeConfig`) from `workDir` or an
-- explicit config path, falling back to deep build/source auto-detection if needed.
---
	function bl.resolveProjectState(workDir, opts)
		opts = opts or {}
		workDir = path.getabsolute(workDir or os.getcwd())
		local cfgPath = opts.configPath or bl.findProjectConfig(workDir)

		if cfgPath and os.isfile(cfgPath) then
			if path.hasextension(cfgPath, ".toml") then
				local st = p.init.loadTomlState(cfgPath)
				if not st then
					return nil, nil, "Failed to load " .. path.getname(cfgPath)
				end
				return st, nil, cfgPath
			elseif schema.isBlmakeScript(cfgPath) then
				local cfg, err = schema.loadConfig(cfgPath)
				if not cfg then
					return nil, nil, err
				end
				return schema.toWizardState(cfg), cfg, cfgPath
			end
		end

		if opts.allowAutoDetect ~= false then
			local st, label = schema.detectStateForGen(workDir)
			return st, nil, label
		end

		return nil, nil, "No project configuration found (run `blmake gen` or `blmake init`)."
	end


---
-- Export `CMakeLists.txt` from `blmake.lua`, `cmake-bns.toml` / `blmake.toml`, or auto-scan.
---
	function bl.exportCmake(opts)
		opts = opts or {}
		local workDir = path.getabsolute(opts.workDir or os.getcwd())
		local state, blCfg, srcOrErr = bl.resolveProjectState(workDir, opts)
		if not state and not blCfg then
			io.stderr:write(tostring(srcOrErr) .. "\n")
			return false
		end

		local outPath = opts.outputPath or path.join(workDir, "CMakeLists.txt")
		local content = blCfg
			and cm.generateFromBlmake(blCfg)
			or cm.generateFromState(state, workDir)

		local ok, err = io.writefile(outPath, content)
		if not ok then
			io.stderr:write(string.format("Error writing '%s': %s\n", outPath, tostring(err)))
			return false
		end
		printf("CMakeLists.txt generated successfully! (%s)", path.getrelative(workDir, outPath))
		return true, outPath
	end


---
-- Export standalone `premake5.lua` from `blmake.lua`, `cmake-bns.toml` / `blmake.toml`, or auto-scan.
---
	function bl.exportPremake(opts)
		opts = opts or {}
		local workDir = path.getabsolute(opts.workDir or os.getcwd())
		local state, _, srcOrErr = bl.resolveProjectState(workDir, opts)
		if not state then
			io.stderr:write(tostring(srcOrErr) .. "\n")
			return false
		end

		local outPath = opts.outputPath or path.join(workDir, "premake5.lua")
		local content = p.init.emit.generateLua(state, { filename = path.getname(outPath) })
		local ok, err = io.writefile(outPath, content)
		if not ok then
			io.stderr:write(string.format("Error writing '%s': %s\n", outPath, tostring(err)))
			return false
		end
		printf("%s generated successfully!", path.getrelative(workDir, outPath))
		return true, outPath
	end


---
-- Export declarative TOML config (`cmake-bns.toml` or `blmake.toml`) from `blmake.lua` or auto-scan.
---
	function bl.exportToml(opts)
		opts = opts or {}
		local workDir = path.getabsolute(opts.workDir or os.getcwd())
		local state, blCfg, srcOrErr = bl.resolveProjectState(workDir, opts)
		if not state then
			io.stderr:write(tostring(srcOrErr) .. "\n")
			return false
		end

		local targetName = opts.outputName or (_ARGS and _ARGS[1]) or "cmake-bns.toml"
		if not path.hasextension(targetName, ".toml") then
			targetName = targetName .. ".toml"
		end
		local outPath = opts.outputPath or (path.isabsolute(targetName) and targetName or path.join(workDir, targetName))

		if os.isfile(outPath) and not (opts.force or _OPTIONS["force"]) then
			io.stderr:write(string.format("%s already exists. Pass --force (-f) to overwrite.\n", path.getrelative(workDir, outPath)))
			return false
		end

		local sourceLabel = blCfg and path.getname(blCfg.configPath) or tostring(srcOrErr)
		local content = p.init.steps.renderUnifiedConfig(state, sourceLabel)
		local ok, err = io.writefile(outPath, content)
		if not ok then
			io.stderr:write(string.format("Error writing '%s': %s\n", outPath, tostring(err)))
			return false
		end
		printf("%s generated successfully!", path.getrelative(workDir, outPath))
		return true, outPath
	end


---
-- Generate `blmake.lua` in the requested preset tier (`tiny`, `simple`, `build`, `test`, `full`).
---
	function bl.writeBlmakeConfig(tier, opts)
		opts = opts or {}
		tier = (tier or "full"):lower()
		local workDir = path.getabsolute(opts.workDir or os.getcwd())
		local outPath = opts.outputPath or path.join(workDir, "blmake.lua")
		local force = opts.force or (_OPTIONS["force"] ~= nil)

		if os.isfile(outPath) and not force then
			io.stderr:write("blmake.lua already exists. Pass --force (-f) to overwrite.\n")
			return false
		end

		local state, sourceLabel = schema.detectStateForGen(workDir, opts)
		printf("Generating %s config in %s (detected via %s)...", tier, path.getrelative(workDir, outPath), sourceLabel)
		local contents = schema.renderFromState(state, tier, { workDir = workDir })
		local ok, err = io.writefile(outPath, contents)
		if not ok then
			io.stderr:write("Error writing blmake.lua: " .. tostring(err) .. "\n")
			return false
		end
		print("blmake.lua generated successfully!")
		return true, outPath
	end


---
-- Align inline `--` comments in an existing `blmake.lua` file.
---
	function bl.alignConfigFile(targetPath)
		local pth = targetPath or (_ARGS and _ARGS[1]) or "./blmake.lua"
		local abs = path.getabsolute(pth)
		if not os.isfile(abs) then
			io.stderr:write("Config file not found: " .. tostring(pth) .. "\n")
			return false
		end
		local raw = io.readfile(abs) or ""
		local aligned = schema.alignComments(raw)
		local ok, err = io.writefile(abs, aligned)
		if not ok then
			io.stderr:write("Error writing '" .. tostring(pth) .. "': " .. tostring(err) .. "\n")
			return false
		end
		printf("'%s' comments aligned successfully!", pth)
		return true
	end


---
-- Determine whether `cfg` (loaded from `blmake.lua`) can and should run through
-- the fast zero-clutter direct compiler (vs an active or requested build backend
-- like `ninja`, `gmake`, `cmake`, `vs2022`, or `xcode4`).
---
	function bl.shouldUseDirectCompiler(cfg, opts)
		opts = opts or {}
		if not cfg then
			return false
		end
		if cfg.subprojects and #cfg.subprojects > 0 then
			return false
		end
		for _, t in ipairs(cfg.targets or {}) do
			if t.language == "C#" or t.language == "F#" then
				return false
			end
		end

		-- Explicit `--direct` flag always selects zero-clutter direct compilation
		if opts.direct or (_OPTIONS["direct"] ~= nil) then
			return true
		end

		local reqBackend = opts.backend or _OPTIONS["backend"]
		if reqBackend and reqBackend ~= "" then
			return reqBackend:lower() == "direct"
		end

		if cfg.backend and cfg.backend ~= "" then
			return cfg.backend:lower() == "direct"
		end

		-- If a generated build system (e.g. `build/build.ninja`, `build/Makefile`,
		-- `build/CMakeCache.txt`, VS `.sln`, or Xcode `.xcodeproj`) already exists in
		-- the workspace, defer to that build system instead of bypassing it!
		local detected = opts.detectedBuildSystem
		if detected == nil and p.init and p.init.detectActiveBuildSystem then
			detected = p.init.detectActiveBuildSystem(cfg.workDir, {
				configPath       = cfg.configPath,
				blCfg            = cfg,
				hasProjectConfig = true,
				commandRunner    = opts.commandRunner,
			})
		end
		if detected then
			return false
		end

		return true
	end


---
-- Unified `clean` implementation covering both `blmake.lua` (binaries & `.blmake/`)
-- and `cmake-bns.toml` / `blmake.toml` (`build/` & `bin/`).
---
	function bl.cleanWorkspace(workDir)
		workDir = path.getabsolute(workDir or os.getcwd())
		local cfgPath = bl.findProjectConfig(workDir)
		local cleanedAny = false

		if cfgPath and os.isfile(cfgPath) and schema.isBlmakeScript(cfgPath) then
			local cfg = schema.loadConfig(cfgPath)
			if cfg then
				direct.cleanProject(cfg)
				cleanedAny = true
			end
			local bdirName = (cfg and cfg.buildDir ~= "" and cfg.buildDir)
				or (cfg and cfg.outDir ~= "" and cfg.outDir)
				or "build"
			local bdir = path.isabsolute(bdirName) and bdirName or path.join(workDir, bdirName)
			if bdir ~= workDir and os.isdir(bdir) then
				if os.isfile(path.join(bdir, ".blmake-backend"))
					or os.isfile(path.join(bdir, "Makefile"))
					or os.isfile(path.join(bdir, "build.ninja"))
					or os.isfile(path.join(bdir, "CMakeCache.txt"))
					or os.isdir(path.join(bdir, "obj"))
					or #(os.matchfiles(path.join(bdir, "*.sln"))) > 0
					or #(os.matchfiles(path.join(bdir, "*.slnx"))) > 0
					or #(os.matchfiles(path.join(bdir, "*.workspace"))) > 0
					or #(os.matchdirs(path.join(bdir, "*.xcworkspace"))) > 0
					or #(os.matchdirs(path.join(bdir, "*.xcodeproj"))) > 0
					or #(os.matchfiles(path.join(bdir, "**"))) == 0
				then
					os.rmdir(bdir)
					printf("Removed '%s/'", path.getrelative(workDir, bdir))
				end
			end
			local binDir = path.join(workDir, "bin")
			if os.isdir(binDir) and (
				os.isdir(path.join(binDir, "x86_64"))
				or os.isdir(path.join(binDir, "x86"))
				or os.isdir(path.join(binDir, "AARCH64"))
				or os.isdir(path.join(binDir, "ARM64"))
				or os.isdir(path.join(binDir, "Debug"))
				or os.isdir(path.join(binDir, "Release"))
			) then
				os.rmdir(binDir)
				print("Removed 'bin/'")
			end
		elseif cfgPath and os.isfile(cfgPath) and path.hasextension(cfgPath, ".toml") then
			local st = p.init.loadTomlState(cfgPath)
			if st and st.step1 and st.step1.workspace then
				local bdir = st.step1.workspace.buildDir or "build"
				local absBdir = path.isabsolute(bdir) and bdir or path.join(workDir, bdir)
				if absBdir ~= workDir and os.isdir(absBdir) then
					os.rmdir(absBdir)
					printf("Removed '%s/'", path.getrelative(workDir, absBdir))
					cleanedAny = true
				end
				local binDir = path.join(workDir, "bin")
				if os.isdir(binDir) then
					os.rmdir(binDir)
					print("Removed 'bin/'")
					cleanedAny = true
				end
			end
		end

		local watcherDir = path.join(workDir, direct.WATCHER_DIR)
		if not cleanedAny and os.isdir(watcherDir) then
			direct.cleanWatcherCache(workDir)
			printf("Cleaned incremental cache (%s/)", direct.WATCHER_DIR)
			cleanedAny = true
		end

		if not cleanedAny then
			print("Nothing to clean.")
		end
		return true
	end


	-- =========================================================================
	-- CLI Actions
	-- =========================================================================

	newaction {
		trigger     = "gen",
		shortname   = "Generate blmake.lua or Export Build Files",
		description = "Generate blmake.lua (full, build, simple, tiny, test) or export build files (cmake, premake, toml, compile_commands)",

		execute = function()
			local sub = (_ARGS and _ARGS[1] and _ARGS[1]:lower()) or "full"
			local validTiers = {
				full = true, build = true, simple = true, tiny = true, test = true
			}

			local ok = false
			if validTiers[sub] then
				ok = bl.writeBlmakeConfig(sub)
			elseif sub == "cmake" or sub == "cmakelists" then
				ok = bl.exportCmake()
			elseif sub == "premake" or sub == "premake5" then
				ok = bl.exportPremake()
			elseif sub == "toml" or sub == "cmake-bns" then
				ok = bl.exportToml({ outputName = _ARGS[2] })
			else
				-- Allow `blmake gen compile_commands`, `blmake gen compdb`, `blmake gen ninja`, `blmake gen gmake`, etc.!
				local backend = p.init and p.init.resolveBackendName(sub) or sub
				local act = p.action.get(backend)
				if act and p.action.isConfigurable(act) then
					local cfgPath = bl.findProjectConfig(os.getcwd())
					if not cfgPath or not os.isfile(cfgPath) then
						local okAuto
						okAuto, cfgPath = bl.writeBlmakeConfig("simple")
						if not okAuto then os.exit(1) end
					end
					local errB
					ok, errB = p.init.runBackend(backend, cfgPath)
					if not ok then
						io.stderr:write(tostring(errB) .. "\n")
					end
				else
					io.stderr:write(string.format(
						"Unknown template or generator '%s'. Expected: full, build, simple, tiny, test, cmake, premake, toml, compile_commands, ninja, gmake, vs2022, or xcode4.\n",
						sub
					))
					ok = false
				end
			end

			if not ok then
				os.exit(1)
			end
		end
	}


	newaction {
		trigger     = "cmake",
		shortname   = "Export CMakeLists.txt",
		description = "Generate a clean, modern CMakeLists.txt from blmake.lua, cmake-bns.toml, or directory scan",
		aliases     = { "cmakelists" },

		execute = function()
			if not bl.exportCmake() then
				os.exit(1)
			end
		end
	}


	newaction {
		trigger     = "premake",
		shortname   = "Export premake5.lua",
		description = "Generate a standalone premake5.lua script from blmake.lua, cmake-bns.toml, or directory scan",
		aliases     = { "premake5" },

		execute = function()
			if not bl.exportPremake() then
				os.exit(1)
			end
		end
	}


	newaction {
		trigger     = "toml",
		shortname   = "Export TOML Configuration",
		description = "Export a declarative cmake-bns.toml / blmake.toml from blmake.lua or directory scan",

		execute = function()
			if not bl.exportToml() then
				os.exit(1)
			end
		end
	}


	newaction {
		trigger     = "align",
		shortname   = "Align Lua Comments",
		description = "Align inline '--' comments in blmake.lua",

		execute = function()
			if not bl.alignConfigFile(_ARGS and _ARGS[1]) then
				os.exit(1)
			end
		end
	}


	newaction {
		trigger     = "watch",
		shortname   = "Manage Incremental Builds (.blmake/)",
		description = "Enable content-hashed incremental builds (`watch`, `watch clean`, `watch off`)",

		execute = function()
			local sub = (_ARGS and _ARGS[1] and _ARGS[1]:lower()) or "on"
			local ok
			if sub == "clean" then
				ok = direct.cleanWatcherCache(os.getcwd())
				if ok then print("Incremental build cache cleaned!") end
			elseif sub == "off" or sub == "disable" then
				ok = direct.disableWatch(os.getcwd())
			else
				ok = direct.enableWatch(os.getcwd())
			end
			if not ok then
				os.exit(1)
			end
		end
	}


	newaction {
		trigger     = "rebuild",
		shortname   = "Force Full Clean Recompile",
		description = "Force a full clean recompile using the active build system (-B)",

		execute = function()
			if not p.init.buildAndRunProject({ alsoRun = false, forceRebuild = true }) then
				os.exit(1)
			end
		end
	}
