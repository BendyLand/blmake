--
-- actions/blmake/blmake_cmake.lua
-- Clean, modern CMakeLists.txt generator supporting both single-target and
-- multi-target projects from `blmake.lua`, `cmake-bns.toml` / `blmake.toml`,
-- or auto-detected project directories.
--

	local p = premake
	p.blmake = p.blmake or {}
	p.blmake.cmake = {}
	local cm = p.blmake.cmake
	local schema = p.blmake.schema


	local function cmakeQuotePath(relOrAbs)
		if not relOrAbs or relOrAbs == "" or relOrAbs == "." then
			return '"${CMAKE_CURRENT_SOURCE_DIR}"'
		end
		local norm = relOrAbs:gsub("\\", "/")
		if path.isabsolute(norm) then
			return '"' .. norm .. '"'
		end
		return '"${CMAKE_CURRENT_SOURCE_DIR}/' .. norm .. '"'
	end


	local function cmakeQuoteStr(s)
		s = tostring(s or ""):gsub("\\", "\\\\"):gsub('"', '\\"')
		return '"' .. s .. '"'
	end


	local function cmakeVarIdent(name)
		local id = tostring(name or "TARGET"):upper():gsub("[^%w_]", "_")
		if id:match("^%d") then
			id = "_" .. id
		end
		return id
	end


	local function parseDialectNumber(stdStr)
		if not stdStr or stdStr == "" then
			return nil, false
		end
		local low = stdStr:lower()
		if low:sub(1, 5) == "-std=" then
			low = low:sub(6)
		end
		local isGnu = (low:sub(1, 3) == "gnu")
		for _, pfx in ipairs({ "gnu++", "c++", "cpp", "gnu", "c" }) do
			if low:sub(1, #pfx) == pfx then
				local rest = low:sub(#pfx + 1)
				if rest == "latest" or rest == "2c" then rest = "26"
				elseif rest == "2b" then rest = "23"
				elseif rest == "2a" then rest = "20"
				elseif rest == "1z" then rest = "17"
				elseif rest == "1y" then rest = "14"
				elseif rest == "0x" then rest = "11"
				elseif rest == "03" then rest = "98"
				elseif rest == "18" then rest = "17"
				elseif rest == "89" then rest = "90"
				end
				if rest:match("^%d+$") then
					return rest, isGnu
				end
			end
		end
		if low:match("^%d+$") then
			return low, false
		end
		return nil, isGnu
	end


	local function cmakeHookCommand(cmd)
		cmd = (cmd or ""):match("^%s*(.-)%s*$")
		if cmd == "" then
			return nil
		end
		-- Translate Premake portable tokens to `cmake -E` equivalents!
		if cmd:sub(1, 10) == "{COPYFILE}" then
			local rest = cmd:sub(11):match("^%s*(.-)%s*$")
			return "${CMAKE_COMMAND} -E copy_if_different " .. rest
		elseif cmd:sub(1, 9) == "{COPYDIR}" then
			local rest = cmd:sub(10):match("^%s*(.-)%s*$")
			return "${CMAKE_COMMAND} -E copy_directory " .. rest
		elseif cmd:sub(1, 7) == "{MKDIR}" then
			local rest = cmd:sub(8):match("^%s*(.-)%s*$")
			return "${CMAKE_COMMAND} -E make_directory " .. rest
		end

		if not cmd:find("%s") then
			local fullExpr = path.isabsolute(cmd)
				and ('"' .. cmd .. '"')
				or ('"${CMAKE_CURRENT_SOURCE_DIR}/' .. cmd .. '"')
			if cmd:sub(-3) == ".sh" then return "bash " .. fullExpr end
			if cmd:sub(-3) == ".py" then return "python3 " .. fullExpr end
			if cmd:sub(-3) == ".rb" then return "ruby " .. fullExpr end
			if cmd:sub(-4) == ".lua" then return "lua " .. fullExpr end
			if cmd:sub(-4) == ".ps1" then return "pwsh -File " .. fullExpr end
			return fullExpr
		end
		return cmd
	end


	local function topoSortTargets(targets)
		local byName = {}
		for _, t in ipairs(targets) do
			byName[t.name] = t
		end
		local visited = {}
		local visiting = {}
		local sorted = {}

		local function visit(t)
			if visited[t.name] then return end
			if visiting[t.name] then return end
			visiting[t.name] = true
			for _, lnk in ipairs(t.libs or {}) do
				if byName[lnk] then
					visit(byName[lnk])
				end
			end
			visiting[t.name] = nil
			visited[t.name] = true
			table.insert(sorted, t)
		end

		for _, t in ipairs(targets) do
			visit(t)
		end
		return sorted
	end


	local function normalizeStateToCmakeModel(state, workDir)
		workDir = path.getabsolute(workDir or os.getcwd())
		local s1 = state.step1
		local s2 = state.step2 or {}
		local s3 = state.step3 or {}
		local s4 = state.step4 or {}
		local wks = s1.workspace
		local comp = s3.compiler or {}

		local targets = {}
		for _, st in ipairs(s1.targets) do
			local tdeps  = (s2.deps and s2.deps[st.name]) or {}
			local texps  = (s2.exports and s2.exports[st.name]) or {}
			local tovr   = (s3.targetOverrides and s3.targetOverrides[st.name]) or {}
			local thooks = (s4.hooks and s4.hooks[st.name]) or {}
			local isCpp  = (st.language ~= "C")

			local exclude = tovr.excludeSources or {}
			local expanded, premakeGlobs = schema.resolveFiles(workDir, st.sources or {}, "", exclude, isCpp)

			local warnings = {}
			if comp.warnings == "Extra" then warnings = { "all", "extra" }
			elseif comp.warnings == "High" then warnings = { "all" }
			elseif comp.warnings == "Everything" then warnings = { "all", "extra", "pedantic" }
			end
			if comp.warningsAsErrors then
				table.insert(warnings, "error")
			end

			local platforms = {
				windows = {
					defines     = (s3.platforms and s3.platforms.windows and s3.platforms.windows.defines) or {},
					flags       = (s3.platforms and s3.platforms.windows and s3.platforms.windows.compilerFlags) or {},
					linkerFlags = (s3.platforms and s3.platforms.windows and s3.platforms.windows.linkerFlags) or {},
					libs        = tdeps.windowsLinks or {},
				},
				linux = {
					defines     = (s3.platforms and s3.platforms.linux and s3.platforms.linux.defines) or {},
					flags       = (s3.platforms and s3.platforms.linux and s3.platforms.linux.compilerFlags) or {},
					linkerFlags = (s3.platforms and s3.platforms.linux and s3.platforms.linux.linkerFlags) or {},
					libs        = tdeps.linuxLinks or {},
				},
				macos = {
					defines     = (s3.platforms and s3.platforms.macos and s3.platforms.macos.defines) or {},
					flags       = (s3.platforms and s3.platforms.macos and s3.platforms.macos.compilerFlags) or {},
					linkerFlags = (s3.platforms and s3.platforms.macos and s3.platforms.macos.linkerFlags) or {},
					libs        = tdeps.macosLinks or {},
				},
			}

			table.insert(targets, {
				name            = st.name,
				output          = st.targetName or st.name,
				kind            = st.kind or "ConsoleApp",
				isCpp           = isCpp,
				stdVer          = st.cppdialect or st.cdialect or st.langKey or "",
				outDir          = "",
				rawFiles        = (#premakeGlobs > 0) and premakeGlobs or (st.sources or {}),
				expandedSources = expanded,
				includeDirs     = st.includes or {},
				publicIncludes  = texps.publicIncludes or {},
				publicDefines   = texps.publicDefines or {},
				systemIncludes  = tdeps.systemIncludes or {},
				defines         = tovr.defines or {},
				libDirs         = tdeps.libDirs or {},
				libs            = tdeps.links or {},
				linkerFlags     = tovr.linkerFlags or {},
				frameworkPaths  = {},
				frameworks      = {},
				warnings        = warnings,
				flags           = tovr.compilerFlags or {},
				optimization    = "",
				debugging       = false,
				lto             = comp.ltoInRelease and "-flto" or "",
				profiling       = "",
				sanitizers      = comp.debugSanitizers or {},
				buildType       = "",
				preBuild        = thooks.preBuild or {},
				preLink         = thooks.preLink or {},
				postBuild       = thooks.postBuild or {},
				platforms       = platforms,
			})
		end

		return {
			name    = wks.name or "App",
			version = "0.1.0",
			outDir  = "",
			targets = targets,
		}
	end


	local function hasAnyList(tbl)
		if not tbl then return false end
		for _, k in ipairs({ "defines", "libs", "flags", "linkerFlags" }) do
			if tbl[k] and #tbl[k] > 0 then
				return true
			end
		end
		return false
	end


---
-- Generate modern `CMakeLists.txt` text from a `BlmakeConfig` (via `generateFromBlmake`)
-- or canonical `state` (via `generateFromState`).
---
	function cm.generate(model)
		local sortedTargets = topoSortTargets(model.targets)

		local needC = false
		local needCxx = false
		for _, t in ipairs(sortedTargets) do
			if t.isCpp then
				needCxx = true
			else
				needC = true
			end
			for _, sf in ipairs(t.expandedSources or {}) do
				if sf:sub(-2) == ".c" then
					needC = true
				end
			end
		end
		if not needC and not needCxx then
			needCxx = true
		end

		local langs = {}
		if needC then table.insert(langs, "C") end
		if needCxx then table.insert(langs, "CXX") end

		local out = {}
		table.insert(out, "# CMakeLists.txt generated by blmake")
		table.insert(out, "")
		table.insert(out, "cmake_minimum_required(VERSION 3.16)")
		table.insert(out, "")
		table.insert(out, string.format(
			"project(%s VERSION %s LANGUAGES %s)",
			model.name,
			model.version or "0.1.0",
			table.concat(langs, " ")
		))
		table.insert(out, "")
		table.insert(out, "set(CMAKE_EXPORT_COMPILE_COMMANDS ON)")

		-- Check if all C++ / C targets share a uniform standard so we can emit clean top-level defaults
		local firstTarget = sortedTargets[1]
		if #sortedTargets == 1 and firstTarget then
			local langTag = firstTarget.isCpp and "CXX" or "C"
			local stdNum, isGnu = parseDialectNumber(firstTarget.stdVer)
			if stdNum then
				table.insert(out, string.format("set(CMAKE_%s_STANDARD %s)", langTag, stdNum))
				table.insert(out, string.format("set(CMAKE_%s_STANDARD_REQUIRED ON)", langTag))
				table.insert(out, string.format("set(CMAKE_%s_EXTENSIONS %s)", langTag, isGnu and "ON" or "OFF"))
			end

			if firstTarget.buildType and firstTarget.buildType ~= "" then
				table.insert(out, "")
				table.insert(out, "if(NOT CMAKE_BUILD_TYPE)")
				table.insert(out, "    set(CMAKE_BUILD_TYPE " .. firstTarget.buildType .. ")")
				table.insert(out, "endif()")
			end
		end

		local topOutDir = (model.outDir and model.outDir ~= "") and model.outDir
			or ((#sortedTargets == 1 and firstTarget and firstTarget.outDir ~= "") and firstTarget.outDir or "")
		if topOutDir ~= "" then
			table.insert(out, "")
			table.insert(out, "set(CMAKE_RUNTIME_OUTPUT_DIRECTORY " .. cmakeQuotePath(topOutDir) .. ")")
		end

		for _, t in ipairs(sortedTargets) do
			local cmakeTarget = (#sortedTargets == 1 and t.output ~= "") and t.output or t.name
			local isInterface = (t.kind == "None")
			local isLib = (t.kind == "StaticLib" or t.kind == "SharedLib")
			local pubScope = isInterface and "INTERFACE" or "PUBLIC"
			local privScope = isInterface and "INTERFACE" or "PRIVATE"

			table.insert(out, "")
			if #sortedTargets > 1 then
				table.insert(out, "# -----------------------------------------------------------------------------")
				table.insert(out, string.format("# Target: %s", cmakeTarget))
				table.insert(out, "# -----------------------------------------------------------------------------")
			end

			local srcArgs = {}
			if not isInterface and t.kind ~= "Utility" then
				if t.expandedSources and #t.expandedSources > 0 then
					srcArgs = t.expandedSources
				elseif t.rawFiles and #t.rawFiles > 0 then
					local varName = cmakeVarIdent(cmakeTarget) .. "_SOURCES"
					local globExprs = {}
					for _, rf in ipairs(t.rawFiles) do
						local cleanGlob = rf:gsub("%*%*", "*")
						if t.srcDir and t.srcDir ~= "" and cleanGlob:sub(1, #t.srcDir + 1) ~= (t.srcDir .. "/") then
							cleanGlob = t.srcDir .. "/" .. cleanGlob
						end
						table.insert(globExprs, cmakeQuotePath(cleanGlob))
					end
					table.insert(out, string.format("file(GLOB_RECURSE %s CONFIGURE_DEPENDS %s)", varName, table.concat(globExprs, " ")))
					srcArgs = { "${" .. varName .. "}" }
				end
			end

			if isInterface then
				table.insert(out, string.format("add_library(%s INTERFACE)", cmakeTarget))
			elseif t.kind == "Utility" then
				table.insert(out, string.format("add_custom_target(%s ALL)", cmakeTarget))
			elseif t.kind == "StaticLib" then
				table.insert(out, string.format("add_library(%s STATIC", cmakeTarget))
				for _, s in ipairs(srcArgs) do
					table.insert(out, "    " .. s)
				end
				table.insert(out, ")")
			elseif t.kind == "SharedLib" then
				table.insert(out, string.format("add_library(%s SHARED", cmakeTarget))
				for _, s in ipairs(srcArgs) do
					table.insert(out, "    " .. s)
				end
				table.insert(out, ")")
			else
				table.insert(out, string.format("add_executable(%s", cmakeTarget))
				for _, s in ipairs(srcArgs) do
					table.insert(out, "    " .. s)
				end
				table.insert(out, ")")
			end

			if t.output and t.output ~= "" and t.output ~= cmakeTarget and t.kind ~= "Utility" and not isInterface then
				table.insert(out, string.format(
					"set_target_properties(%s PROPERTIES OUTPUT_NAME %s)",
					cmakeTarget, cmakeQuoteStr(t.output)
				))
			end

			if #sortedTargets > 1 and t.kind ~= "Utility" and not isInterface then
				local langTag = t.isCpp and "CXX" or "C"
				local stdNum, isGnu = parseDialectNumber(t.stdVer)
				if stdNum then
					table.insert(out, string.format(
						"set_target_properties(%s PROPERTIES %s_STANDARD %s %s_STANDARD_REQUIRED ON %s_EXTENSIONS %s)",
						cmakeTarget, langTag, stdNum, langTag, langTag, isGnu and "ON" or "OFF"
					))
				end
			end

			if t.publicIncludes and #t.publicIncludes > 0 then
				table.insert(out, "")
				table.insert(out, string.format("target_include_directories(%s %s", cmakeTarget, pubScope))
				for _, inc in ipairs(t.publicIncludes) do
					table.insert(out, "    " .. cmakeQuotePath(inc))
				end
				table.insert(out, ")")
			end

			if t.includeDirs and #t.includeDirs > 0 then
				-- Avoid duplicating public includes in PRIVATE scope
				local privIncs = {}
				for _, inc in ipairs(t.includeDirs) do
					if not (t.publicIncludes and table.contains(t.publicIncludes, inc)) then
						table.insert(privIncs, inc)
					end
				end
				if #privIncs > 0 then
					table.insert(out, "")
					local incScope = (isLib and (#(t.publicIncludes or {}) == 0)) and privScope or privScope
					table.insert(out, string.format("target_include_directories(%s %s", cmakeTarget, incScope))
					for _, inc in ipairs(privIncs) do
						table.insert(out, "    " .. cmakeQuotePath(inc))
					end
					table.insert(out, ")")
				end
			end

			if t.systemIncludes and #t.systemIncludes > 0 then
				table.insert(out, "")
				table.insert(out, string.format("target_include_directories(%s SYSTEM %s", cmakeTarget, privScope))
				for _, inc in ipairs(t.systemIncludes) do
					table.insert(out, "    " .. cmakeQuotePath(inc))
				end
				table.insert(out, ")")
			end

			if t.publicDefines and #t.publicDefines > 0 then
				table.insert(out, "")
				table.insert(out, string.format("target_compile_definitions(%s %s", cmakeTarget, pubScope))
				for _, def in ipairs(t.publicDefines) do
					table.insert(out, "    " .. def)
				end
				table.insert(out, ")")
			end

			if t.defines and #t.defines > 0 then
				table.insert(out, "")
				table.insert(out, string.format("target_compile_definitions(%s %s", cmakeTarget, privScope))
				for _, def in ipairs(t.defines) do
					table.insert(out, "    " .. def)
				end
				table.insert(out, ")")
			end

			if not isInterface and t.kind ~= "Utility" then
				local compileOpts = {}
				for _, w in ipairs(t.warnings or {}) do
					table.insert(compileOpts, "-W" .. w)
				end
				for _, f in ipairs(t.flags or {}) do
					table.insert(compileOpts, f)
				end
				if t.optimization and t.optimization ~= "" then
					table.insert(compileOpts, t.optimization)
				end
				if t.profiling and t.profiling ~= "" then
					table.insert(compileOpts, t.profiling)
				end
				if t.lto and t.lto ~= "" then
					table.insert(compileOpts, t.lto)
				end
				if t.debugging then
					table.insert(compileOpts, "-g")
				end
				for _, fp in ipairs(t.frameworkPaths or {}) do
					table.insert(compileOpts, "-F" .. fp)
				end

				local sanFlags = {}
				for _, san in ipairs(t.sanitizers or {}) do
					local low = san:lower()
					if low == "address" or low == "asan" then table.insert(sanFlags, "address")
					elseif low == "undefined" or low == "undefinedbehavior" or low == "ub" then table.insert(sanFlags, "undefined")
					elseif low == "thread" or low == "tsan" then table.insert(sanFlags, "thread")
					end
				end
				if #sanFlags > 0 then
					table.insert(compileOpts, "-fsanitize=" .. table.concat(sanFlags, ","))
				end

				if #compileOpts > 0 then
					table.insert(out, "")
					table.insert(out, string.format("target_compile_options(%s PRIVATE", cmakeTarget))
					for _, opt in ipairs(compileOpts) do
						table.insert(out, "    " .. opt)
					end
					table.insert(out, ")")
				end
			end

			if t.libDirs and #t.libDirs > 0 then
				table.insert(out, "")
				table.insert(out, string.format("target_link_directories(%s %s", cmakeTarget, privScope))
				for _, dir in ipairs(t.libDirs) do
					table.insert(out, "    " .. cmakeQuotePath(dir))
				end
				table.insert(out, ")")
			end

			if (t.libs and #t.libs > 0) or (t.frameworks and #t.frameworks > 0) then
				table.insert(out, "")
				table.insert(out, string.format("target_link_libraries(%s %s", cmakeTarget, privScope))
				for _, lib in ipairs(t.libs or {}) do
					if lib:sub(-10) == ".framework" then
						table.insert(out, '    "-framework ' .. lib:sub(1, -11) .. '"')
					else
						table.insert(out, "    " .. lib)
					end
				end
				for _, fw in ipairs(t.frameworks or {}) do
					local cleanFw = fw:sub(-10) == ".framework" and fw:sub(1, -11) or fw
					table.insert(out, '    "-framework ' .. cleanFw .. '"')
				end
				table.insert(out, ")")
			end

			if not isInterface and t.kind ~= "Utility" then
				local linkOpts = {}
				if t.lto and t.lto ~= "" then table.insert(linkOpts, t.lto) end
				if t.profiling and t.profiling ~= "" then table.insert(linkOpts, t.profiling) end
				for _, lf in ipairs(t.linkerFlags or {}) do table.insert(linkOpts, lf) end
				for _, fp in ipairs(t.frameworkPaths or {}) do table.insert(linkOpts, "-F" .. fp) end

				local sanFlags = {}
				for _, san in ipairs(t.sanitizers or {}) do
					local low = san:lower()
					if low == "address" or low == "asan" then table.insert(sanFlags, "address")
					elseif low == "undefined" or low == "undefinedbehavior" or low == "ub" then table.insert(sanFlags, "undefined")
					elseif low == "thread" or low == "tsan" then table.insert(sanFlags, "thread")
					end
				end
				if #sanFlags > 0 then
					table.insert(linkOpts, "-fsanitize=" .. table.concat(sanFlags, ","))
				end

				if #linkOpts > 0 then
					table.insert(out, "")
					table.insert(out, string.format("target_link_options(%s PRIVATE", cmakeTarget))
					for _, opt in ipairs(linkOpts) do
						table.insert(out, "    " .. opt)
					end
					table.insert(out, ")")
				end
			end

			-- Per-OS platform rules (`WIN32`, `APPLE`, `UNIX AND NOT APPLE`)
			local osBlocks = {
				{ key = "windows", cond = "WIN32" },
				{ key = "macos",   cond = "APPLE" },
				{ key = "linux",   cond = "UNIX AND NOT APPLE" },
			}
			for _, osEntry in ipairs(osBlocks) do
				local pblk = t.platforms and t.platforms[osEntry.key]
				if hasAnyList(pblk) then
					table.insert(out, "")
					table.insert(out, string.format("if(%s)", osEntry.cond))
					if pblk.defines and #pblk.defines > 0 then
						table.insert(out, string.format("    target_compile_definitions(%s %s %s)", cmakeTarget, privScope, table.concat(pblk.defines, " ")))
					end
					if pblk.flags and #pblk.flags > 0 and not isInterface then
						table.insert(out, string.format("    target_compile_options(%s PRIVATE %s)", cmakeTarget, table.concat(pblk.flags, " ")))
					end
					if pblk.libs and #pblk.libs > 0 then
						local osLibs = {}
						for _, l in ipairs(pblk.libs) do
							if l:sub(-10) == ".framework" then
								table.insert(osLibs, '"-framework ' .. l:sub(1, -11) .. '"')
							else
								table.insert(osLibs, l)
							end
						end
						table.insert(out, string.format("    target_link_libraries(%s %s %s)", cmakeTarget, privScope, table.concat(osLibs, " ")))
					end
					if pblk.linkerFlags and #pblk.linkerFlags > 0 and not isInterface then
						table.insert(out, string.format("    target_link_options(%s PRIVATE %s)", cmakeTarget, table.concat(pblk.linkerFlags, " ")))
					end
					table.insert(out, "endif()")
				end
			end

			-- Lifecycle hooks (`PRE_BUILD`, `PRE_LINK`, `POST_BUILD`)
			if not isInterface then
				local hookStages = {
					{ list = t.preBuild,  stage = "PRE_BUILD",  label = "pre-build" },
					{ list = t.preLink,   stage = "PRE_LINK",   label = "pre-link" },
					{ list = t.postBuild, stage = "POST_BUILD", label = "post-build" },
				}
				for _, hs in ipairs(hookStages) do
					if hs.list and #hs.list > 0 then
						table.insert(out, "")
						table.insert(out, string.format("add_custom_command(TARGET %s %s", cmakeTarget, hs.stage))
						table.insert(out, string.format('    COMMAND ${CMAKE_COMMAND} -E echo "Running %s step..."', hs.label))
						for _, rawHook in ipairs(hs.list) do
							local hcmd = cmakeHookCommand(rawHook)
							if hcmd then
								table.insert(out, "    COMMAND " .. hcmd)
							end
						end
						table.insert(out, '    WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"')
						table.insert(out, ")")
					end
				end
			end
		end

		table.insert(out, "")
		return table.concat(out, "\n")
	end


	function cm.generateFromBlmake(cfg)
		return cm.generate(cfg)
	end


	function cm.generateFromState(state, workDir)
		local model = normalizeStateToCmakeModel(state, workDir)
		return cm.generate(model)
	end
