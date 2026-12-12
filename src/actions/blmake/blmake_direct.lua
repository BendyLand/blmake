--
-- actions/blmake/blmake_direct.lua
-- Fast zero-clutter direct C/C++ compiler & content-hashed incremental `.blmake/`
-- build engine, supporting single-target and multi-target projects, pre/post-build
-- hooks, environment variables, `watch`, `rebuild`, `run`, and `clean`.
--

	local p = premake
	p.blmake = p.blmake or {}
	p.blmake.direct = {}
	local direct = p.blmake.direct
	local schema = p.blmake.schema


	direct.WATCHER_DIR = ".blmake"

	local VALID_COMPILERS = {
		"gcc", "g++", "clang", "clang++", "cosmocc", "cosmoc++", "emcc", "em++", "tcc", "cl", "msvc"
	}


	local function quoteShellArg(s)
		s = tostring(s or "")
		if s == "" then
			return '""'
		end
		if not s:find("[^%w%._%-%/%:%=%+,%@]") then
			return s
		end
		if os.ishost("windows") then
			return '"' .. s:gsub('"', '\\"') .. '"'
		end
		return "'" .. s:gsub("'", "'\\''") .. "'"
	end


	local function hostOsPlatformKey()
		if os.ishost("windows") then return "windows" end
		if os.ishost("macosx") then return "macos" end
		return "linux"
	end


	local function isValidCompiler(compiler)
		local low = (compiler or ""):lower()
		for _, vc in ipairs(VALID_COMPILERS) do
			if low:find(vc, 1, true) then
				return true
			end
		end
		return false
	end


	local function resolveAvailableCompiler(compiler, isCpp)
		if not isValidCompiler(compiler) then
			io.stderr:write(string.format("Error: Invalid compiler '%s'.\n", tostring(compiler)))
			print("Valid compilers: gcc, g++, clang, clang++, cosmocc, emcc, tcc, msvc")
			return nil
		end
		local pathEnv = os.getenv("PATH") or ""
		local binName = compiler:match("^([^%s]+)") or compiler
		if path.isabsolute(binName) or os.pathsearch(binName, pathEnv) then
			return compiler
		end
		-- Graceful fallback between gcc/g++ and clang/clang++ if default isn't installed
		if binName == "g++" and os.pathsearch("clang++", pathEnv) then
			return "clang++"
		elseif binName == "gcc" and os.pathsearch("clang", pathEnv) then
			return "clang"
		elseif binName == "clang++" and os.pathsearch("g++", pathEnv) then
			return "g++"
		elseif binName == "clang" and os.pathsearch("gcc", pathEnv) then
			return "gcc"
		end
		return compiler
	end


	local function appendUnique(dst, item)
		if item and item ~= "" and not table.contains(dst, item) then
			table.insert(dst, item)
		end
	end


	local function topoSortTargets(targets)
		local byName = {}
		for _, t in ipairs(targets) do
			byName[t.name] = t
		end
		local visited, visiting, sorted = {}, {}, {}
		local function visit(t)
			if visited[t.name] or visiting[t.name] then return end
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
		return sorted, byName
	end


	function direct.resolveTargetOutputPath(cfg, t)
		local baseOutDir = (t.outDir and t.outDir ~= "") and t.outDir or cfg.outDir or ""
		local outName = (t.output and t.output ~= "") and t.output or t.name

		if t.kind == "StaticLib" then
			local fname = outName
			if os.ishost("windows") then
				if fname:sub(-4):lower() ~= ".lib" then fname = fname .. ".lib" end
			else
				if fname:sub(1, 3) ~= "lib" then fname = "lib" .. fname end
				if fname:sub(-2) ~= ".a" then fname = fname .. ".a" end
			end
			local dir = (baseOutDir ~= "") and baseOutDir or (direct.WATCHER_DIR .. "/lib")
			return path.join(dir, fname)
		elseif t.kind == "SharedLib" then
			local fname = outName
			if os.ishost("windows") then
				if fname:sub(-4):lower() ~= ".dll" then fname = fname .. ".dll" end
			elseif os.ishost("macosx") then
				if fname:sub(1, 3) ~= "lib" then fname = "lib" .. fname end
				if fname:sub(-6) ~= ".dylib" then fname = fname .. ".dylib" end
			else
				if fname:sub(1, 3) ~= "lib" then fname = "lib" .. fname end
				if fname:sub(-3) ~= ".so" then fname = fname .. ".so" end
			end
			local dir = (baseOutDir ~= "") and baseOutDir or "."
			return (dir == ".") and fname or path.join(dir, fname)
		end

		if outName == "" then
			outName = os.ishost("windows") and "a.exe" or "a.out"
		elseif os.ishost("windows") and not outName:find("%.") then
			outName = outName .. ".exe"
		end
		if baseOutDir == "" then
			return outName
		end
		return path.join(baseOutDir, outName)
	end


	function direct.objectPathFor(workDir, watcherDir, targetPrefix, sourceRelPath)
		local norm = path.normalize(sourceRelPath):gsub("\\", "/")
		local parts = {}
		if targetPrefix and targetPrefix ~= "" then
			table.insert(parts, targetPrefix)
		end
		for seg in norm:gmatch("[^/]+") do
			if seg == ".." then
				table.insert(parts, "__")
			elseif seg ~= "." and seg ~= "" then
				table.insert(parts, seg)
			end
		end
		local joined = table.concat(parts, "/")
		local dot = joined:match("^.*()%.")
		if dot then
			joined = joined:sub(1, dot - 1) .. ".o"
		else
			joined = joined .. ".o"
		end
		return path.join(workDir, watcherDir, "obj", joined)
	end


	local function applyEnvVars(cfg)
		for _, ev in ipairs(cfg.envVars or {}) do
			if os.setenv then
				os.setenv(ev.key, ev.value)
			end
		end
	end


	local function executeShellInDir(workDir, cmd)
		local prevDir = os.getcwd()
		os.chdir(workDir)
		local ok = os.execute(cmd)
		os.chdir(prevDir)
		return (ok == true or ok == 0)
	end


	local function runHooks(workDir, label, hookList)
		for _, rawCmd in ipairs(hookList or {}) do
			local cmd = (rawCmd or ""):match("^%s*(.-)%s*$")
			if cmd ~= "" then
				-- Handle Premake portable tokens natively!
				if cmd:sub(1, 7) == "{MKDIR}" then
					local dirArg = cmd:sub(8):match("^%s*(.-)%s*$")
					os.mkdir(path.isabsolute(dirArg) and dirArg or path.join(workDir, dirArg))
				elseif cmd:sub(1, 10) == "{COPYFILE}" then
					local s, d = cmd:sub(11):match("^%s*(%S+)%s+(%S+)%s*$")
					if s and d then
						local srcAbs = path.isabsolute(s) and s or path.join(workDir, s)
						local dstAbs = path.isabsolute(d) and d or path.join(workDir, d)
						os.mkdir(path.getdirectory(dstAbs))
						os.copyfile(srcAbs, dstAbs)
					end
				elseif cmd:sub(1, 9) == "{COPYDIR}" then
					local s, d = cmd:sub(10):match("^%s*(%S+)%s+(%S+)%s*$")
					if s and d then
						local srcAbs = path.isabsolute(s) and s or path.join(workDir, s)
						local dstAbs = path.isabsolute(d) and d or path.join(workDir, d)
						os.mkdir(dstAbs)
						for _, f in ipairs(os.matchfiles(path.join(srcAbs, "**"))) do
							local rel = path.getrelative(srcAbs, f)
							local targetF = path.join(dstAbs, rel)
							os.mkdir(path.getdirectory(targetF))
							os.copyfile(f, targetF)
						end
					end
				else
					-- Ensure standalone script files are executable if directly invoked
					if not cmd:find("%s") then
						local absScript = path.isabsolute(cmd) and cmd or path.join(workDir, cmd)
						if os.isfile(absScript) and not os.ishost("windows") then
							os.chmod(absScript, "755")
						end
					end
					local execCmd = schema.hookToShellCommand(cmd)
					printf("Running %s script: %s", label, cmd)
					if not executeShellInDir(workDir, execCmd) then
						io.stderr:write(string.format("Error running %s script: %s\n", label, cmd))
						return false
					end
				end
			end
		end
		return true
	end


	local function collectInheritedUsage(t, targetByName)
		local incDirs = {}
		local defs = {}
		local visited = {}

		local function walk(curr)
			for _, lnk in ipairs(curr.libs or {}) do
				local sib = targetByName[lnk]
				if sib and not visited[sib.name] then
					visited[sib.name] = true
					for _, pi in ipairs(sib.publicIncludes or {}) do appendUnique(incDirs, pi) end
					if #sib.publicIncludes == 0 then
						for _, ii in ipairs(sib.includeDirs or {}) do appendUnique(incDirs, ii) end
					end
					for _, pd in ipairs(sib.publicDefines or {}) do appendUnique(defs, pd) end
					walk(sib)
				end
			end
		end

		walk(t)
		return incDirs, defs
	end


	local function buildTargetFlags(cfg, t, targetByName, builtOutputs, modeOverride)
		local osKey = hostOsPlatformKey()
		local wsPlat = (cfg.platforms and cfg.platforms[osKey]) or {}
		local tgPlat = (t.platforms and t.platforms[osKey]) or {}
		local inheritedIncs, inheritedDefs = collectInheritedUsage(t, targetByName)

		local mode = (modeOverride or t.buildType or ""):lower()

		local cparts = {}
		if t.stdVer and t.stdVer ~= "" then
			local stdFlag = (t.stdVer:sub(1, 5) == "-std=") and t.stdVer or ("-std=" .. t.stdVer)
			table.insert(cparts, stdFlag)
		end

		if t.kind == "SharedLib" and not os.ishost("windows") then
			table.insert(cparts, "-fPIC")
		end

		local allDefs = {}
		for _, d in ipairs(t.publicDefines or {}) do appendUnique(allDefs, d) end
		for _, d in ipairs(t.defines or {}) do appendUnique(allDefs, d) end
		for _, d in ipairs(inheritedDefs) do appendUnique(allDefs, d) end
		for _, d in ipairs(wsPlat.defines or {}) do appendUnique(allDefs, d) end
		for _, d in ipairs(tgPlat.defines or {}) do appendUnique(allDefs, d) end
		if mode == "debug" then
			appendUnique(allDefs, "DEBUG")
		elseif mode == "release" or mode == "relwithdebinfo" or mode == "minsizerel" then
			appendUnique(allDefs, "NDEBUG")
		end
		for _, d in ipairs(allDefs) do
			table.insert(cparts, quoteShellArg("-D" .. d))
		end

		for _, f in ipairs(t.flags or {}) do table.insert(cparts, f) end
		for _, f in ipairs(wsPlat.flags or {}) do table.insert(cparts, f) end
		for _, f in ipairs(tgPlat.flags or {}) do table.insert(cparts, f) end

		local optFlag = t.optimization or ""
		local dbgFlag = t.debugging
		if mode == "debug" then
			if optFlag == "" then optFlag = "-O0" end
			if not t.debuggingExplicit then dbgFlag = true end
		elseif mode == "release" then
			if optFlag == "" then optFlag = "-O2" end
		elseif mode == "relwithdebinfo" then
			if optFlag == "" then optFlag = "-O2" end
			if not t.debuggingExplicit then dbgFlag = true end
		elseif mode == "minsizerel" then
			if optFlag == "" then optFlag = "-Os" end
		end

		if optFlag ~= "" then table.insert(cparts, optFlag) end
		if t.profiling and t.profiling ~= "" then table.insert(cparts, t.profiling) end
		if t.lto and t.lto ~= "" and mode ~= "debug" then table.insert(cparts, t.lto) end

		for _, w in ipairs(t.warnings or {}) do
			table.insert(cparts, "-W" .. w)
		end
		if t.warningsAsErrors and not table.contains(t.warnings or {}, "error") then
			table.insert(cparts, "-Werror")
		end
		if dbgFlag then
			table.insert(cparts, "-g")
		end

		local sanList = {}
		for _, san in ipairs(t.sanitizers or {}) do
			local low = san:lower()
			if low == "address" or low == "asan" then appendUnique(sanList, "address")
			elseif low == "undefined" or low == "undefinedbehavior" or low == "ub" then appendUnique(sanList, "undefined")
			elseif low == "thread" or low == "tsan" then appendUnique(sanList, "thread")
			end
		end
		if #sanList > 0 then
			table.insert(cparts, "-fsanitize=" .. table.concat(sanList, ","))
		end

		local allIncs = {}
		for _, inc in ipairs(t.publicIncludes or {}) do appendUnique(allIncs, inc) end
		for _, inc in ipairs(t.includeDirs or {}) do appendUnique(allIncs, inc) end
		for _, inc in ipairs(inheritedIncs) do appendUnique(allIncs, inc) end
		for _, inc in ipairs(allIncs) do
			table.insert(cparts, quoteShellArg("-I" .. inc))
		end
		for _, sinc in ipairs(t.systemIncludes or {}) do
			table.insert(cparts, "-isystem " .. quoteShellArg(sinc))
		end
		for _, fp in ipairs(t.frameworkPaths or {}) do
			table.insert(cparts, quoteShellArg("-F" .. fp))
		end

		-- Link flags
		local lparts = {}
		if t.kind == "SharedLib" then
			table.insert(lparts, "-shared")
		end
		if optFlag ~= "" then table.insert(lparts, optFlag) end
		if t.profiling and t.profiling ~= "" then table.insert(lparts, t.profiling) end
		if t.lto and t.lto ~= "" and mode ~= "debug" then table.insert(lparts, t.lto) end
		if #sanList > 0 then
			table.insert(lparts, "-fsanitize=" .. table.concat(sanList, ","))
		end

		for _, ld in ipairs(t.libDirs or {}) do
			table.insert(lparts, quoteShellArg("-L" .. ld))
		end

		local allLibs = {}
		for _, l in ipairs(t.libs or {}) do appendUnique(allLibs, l) end
		for _, l in ipairs(wsPlat.libs or {}) do appendUnique(allLibs, l) end
		for _, l in ipairs(tgPlat.libs or {}) do appendUnique(allLibs, l) end

		for _, lib in ipairs(allLibs) do
			local sib = targetByName[lib]
			if sib then
				if sib.kind == "StaticLib" and builtOutputs[sib.name] then
					table.insert(lparts, quoteShellArg(builtOutputs[sib.name]))
					-- Also forward transitive external libs from static library!
					for _, subLib in ipairs(sib.libs or {}) do
						if not targetByName[subLib] then
							table.insert(lparts, quoteShellArg("-l" .. subLib))
						end
					end
				elseif sib.kind == "SharedLib" and builtOutputs[sib.name] then
					local soDir = path.getdirectory(builtOutputs[sib.name])
					if soDir ~= "" and soDir ~= "." then
						table.insert(lparts, quoteShellArg("-L" .. soDir))
						if not os.ishost("windows") then
							table.insert(lparts, quoteShellArg("-Wl,-rpath," .. path.getabsolute(path.join(cfg.workDir, soDir))))
						end
					end
					local linkName = (sib.output ~= "" and sib.output) or sib.name
					table.insert(lparts, quoteShellArg("-l" .. linkName))
				end
			elseif lib:sub(-10) == ".framework" then
				table.insert(lparts, "-framework " .. quoteShellArg(lib:sub(1, -11)))
			else
				table.insert(lparts, quoteShellArg("-l" .. lib))
			end
		end

		for _, lf in ipairs(t.linkerFlags or {}) do table.insert(lparts, lf) end
		for _, lf in ipairs(wsPlat.linkerFlags or {}) do table.insert(lparts, lf) end
		for _, lf in ipairs(tgPlat.linkerFlags or {}) do table.insert(lparts, lf) end
		for _, fp in ipairs(t.frameworkPaths or {}) do table.insert(lparts, quoteShellArg("-F" .. fp)) end
		for _, fw in ipairs(t.frameworks or {}) do
			local cleanFw = fw:sub(-10) == ".framework" and fw:sub(1, -11) or fw
			table.insert(lparts, "-framework " .. quoteShellArg(cleanFw))
		end

		local cstr = (#cparts > 0) and (" " .. table.concat(cparts, " ")) or ""
		local lstr = (#lparts > 0) and (" " .. table.concat(lparts, " ")) or ""
		return cstr, lstr, allIncs
	end


	local function hashString(s)
		if string.fnv1a then
			return string.fnv1a(s)
		end
		return string.sha1(s)
	end


	local function hashFile(absPath)
		if os.hashfile then
			return os.hashfile(absPath)
		end
		local content = io.readfile(absPath)
		if not content then return nil end
		return hashString(content)
	end


	local function computeHeadersHash(workDir, t, allIncs)
		local roots = {}
		local srcRoot = (t.srcDir and t.srcDir ~= "") and path.join(workDir, t.srcDir) or workDir
		table.insert(roots, srcRoot)
		for _, inc in ipairs(allIncs or {}) do
			if not path.isabsolute(inc) then
				local pth = path.join(workDir, inc)
				if not table.contains(roots, pth) then
					table.insert(roots, pth)
				end
			end
		end

		local headerFiles = {}
		for _, root in ipairs(roots) do
			if os.isdir(root) then
				for _, absF in ipairs(os.matchfiles(path.join(root, "**"))) do
					local rel = path.getrelative(workDir, absF)
					local skip = false
					for seg in rel:gmatch("[^/]+") do
						if seg:sub(1, 1) == "." or seg == "build" or seg == "obj" then
							skip = true
							break
						end
					end
					if not skip and schema.isHeaderExtension(rel) then
						appendUnique(headerFiles, rel)
					end
				end
			end
		end

		table.sort(headerFiles)
		local buf = {}
		for _, hdrRel in ipairs(headerFiles) do
			local h = hashFile(path.join(workDir, hdrRel)) or ""
			table.insert(buf, hdrRel .. ":" .. h .. "\n")
		end
		return hashString(table.concat(buf))
	end


	local function loadHashCache(cacheFile)
		local cache = {}
		if not os.isfile(cacheFile) then
			return cache
		end
		local raw = io.readfile(cacheFile) or ""
		for line in raw:gmatch("[^\r\n]+") do
			local tab = line:find("\t", 1, true)
			if tab then
				cache[line:sub(1, tab - 1)] = line:sub(tab + 1)
			end
		end
		return cache
	end


	local function saveHashCache(cacheFile, cache)
		os.mkdir(path.getdirectory(cacheFile))
		local keys = {}
		for k, _ in pairs(cache) do
			table.insert(keys, k)
		end
		table.sort(keys)
		local lines = {}
		for _, k in ipairs(keys) do
			table.insert(lines, k .. "\t" .. cache[k])
		end
		io.writefile(cacheFile, table.concat(lines, "\n") .. "\n")
	end


---
-- Compile a `BlmakeConfig` (either single-target or multi-target).
-- @param cfg   Normalized `BlmakeConfig` from `blmake_schema.loadConfig`
-- @param opts  `{ forceRebuild = bool, forceIncremental = bool, target = string, mode = string }`
---
	function direct.executeBuild(cfg, opts)
		opts = opts or {}
		local workDir = cfg.workDir
		applyEnvVars(cfg)

		local sortedTargets, targetByName = topoSortTargets(cfg.targets)

		-- Filter to requested target (plus its dependencies) if `--target=NAME` was specified
		local activeSet = nil
		if opts.target and opts.target ~= "" then
			local foundTarget = nil
			for _, t in ipairs(sortedTargets) do
				if t.name:lower() == opts.target:lower() or (t.output and t.output:lower() == opts.target:lower()) then
					foundTarget = t
					break
				end
			end
			if not foundTarget then
				io.stderr:write(string.format("Error: Target '%s' not found.\n", opts.target))
				return false
			end
			activeSet = {}
			local function mark(t)
				if activeSet[t.name] then return end
				activeSet[t.name] = true
				for _, lnk in ipairs(t.libs or {}) do
					if targetByName[lnk] then mark(targetByName[lnk]) end
				end
			end
			mark(foundTarget)
		end

		local watcherPath = path.join(workDir, direct.WATCHER_DIR)
		local useIncremental = opts.forceIncremental
			or os.isdir(watcherPath)
			or (#sortedTargets > 1)
			or (sortedTargets[1] and (sortedTargets[1].kind == "StaticLib" or sortedTargets[1].kind == "SharedLib"))

		if useIncremental and opts.forceRebuild then
			direct.cleanWatcherCache(workDir)
		end

		local cacheFile = path.join(watcherPath, "hashes.txt")
		local cache = useIncremental and loadHashCache(cacheFile) or {}
		local builtOutputs = {}
		local anyWorkDone = false
		local lastOutput = nil

		for _, t in ipairs(sortedTargets) do
			if not activeSet or activeSet[t.name] then
				if t.kind == "None" or t.kind == "Utility" then
					if not runHooks(workDir, "pre-build", t.preBuild) then return false end
					if not runHooks(workDir, "post-build", t.postBuild) then return false end
				else
					local compiler = resolveAvailableCompiler(t.compiler, t.isCpp)
					if not compiler then
						return false
					end

					if not runHooks(workDir, "pre-build", t.preBuild) then
						return false
					end

					local sources = t.expandedSources or {}
					if #sources == 0 then
						io.stderr:write(string.format("Error: No source files configured for target '%s'.\n", t.name))
						return false
					end

					local outRel = direct.resolveTargetOutputPath(cfg, t)
					local outAbs = path.isabsolute(outRel) and outRel or path.join(workDir, outRel)
					local outParent = path.getdirectory(outAbs)
					if outParent and outParent ~= "" then
						os.mkdir(outParent)
					end

					local compileFlags, linkFlags, allIncs = buildTargetFlags(cfg, t, targetByName, builtOutputs, opts.mode)

					if not useIncremental then
						-- Classic zero-clutter single-shot compile & link
						local cmdParts = { compiler .. compileFlags }
						for _, src in ipairs(sources) do
							table.insert(cmdParts, quoteShellArg(src))
						end
						if linkFlags ~= "" then
							table.insert(cmdParts, linkFlags:sub(2))
						end
						table.insert(cmdParts, "-o " .. quoteShellArg(outRel))
						local fullCmd = table.concat(cmdParts, " ")

						print(fullCmd)
						print("")
						if not os.ishost("windows") and os.isfile(outAbs) then
							os.remove(outAbs)
						end
						if not executeShellInDir(workDir, fullCmd) then
							return false
						end
						if not runHooks(workDir, "post-build", t.postBuild) then
							return false
						end
						print("Compiled successfully!\n")
						anyWorkDone = true
					else
						local tgtPrefix = (#sortedTargets > 1) and t.name or ""
						local keyPfx = (#sortedTargets > 1) and (t.name .. "::") or ""

						local compileSig = hashString(compiler .. compileFlags)
						local headersSig = computeHeadersHash(workDir, t, allIncs)

						-- Include hashes of linked sibling static libraries in link signature
						local sibHashes = ""
						for _, lnk in ipairs(t.libs or {}) do
							local sib = targetByName[lnk]
							if sib and builtOutputs[sib.name] then
								local absSib = path.join(workDir, builtOutputs[sib.name])
								sibHashes = sibHashes .. "|" .. (hashFile(absSib) or "")
							end
						end
						local linkSig = hashString(compiler .. linkFlags .. " -> " .. outRel .. sibHashes)

						if cache[keyPfx .. "__compile_flags__"] ~= compileSig
							or cache[keyPfx .. "__headers__"] ~= headersSig
						then
							local objRoot = (tgtPrefix ~= "")
								and path.join(watcherPath, "obj", tgtPrefix)
								or path.join(watcherPath, "obj")
							if os.isdir(objRoot) then
								os.rmdir(objRoot)
							end
							for k, _ in pairs(cache) do
								if keyPfx == "" or k:sub(1, #keyPfx) == keyPfx then
									cache[k] = nil
								end
							end
							cache[keyPfx .. "__compile_flags__"] = compileSig
							cache[keyPfx .. "__headers__"] = headersSig
							saveHashCache(cacheFile, cache)
						end

						local toCompile = {}
						local objRelList = {}

						for _, src in ipairs(sources) do
							local absSrc = path.isabsolute(src) and src or path.join(workDir, src)
							local currHash = hashFile(absSrc)
							if not currHash then
								io.stderr:write(string.format("Error: Source file not found: %s\n", src))
								return false
							end
							local objAbs = direct.objectPathFor(workDir, direct.WATCHER_DIR, tgtPrefix, src)
							local objRel = path.getrelative(workDir, objAbs)
							table.insert(objRelList, objRel)

							local srcKey = keyPfx .. src
							if cache[srcKey] ~= currHash or not os.isfile(objAbs) then
								local cmd = string.format(
									"%s%s -c %s -o %s",
									compiler, compileFlags, quoteShellArg(src), quoteShellArg(objRel)
								)
								table.insert(toCompile, {
									srcKey = srcKey,
									objAbs = objAbs,
									hash   = currHash,
									cmd    = cmd,
								})
							end
						end

						local needLink = (#toCompile > 0)
							or (cache[keyPfx .. "__link_flags__"] ~= linkSig)
							or (not os.isfile(outAbs))

						if needLink then
							local linkCmd
							if t.kind == "StaticLib" then
								if os.isfile(outAbs) then os.remove(outAbs) end
								local arParts = { "ar rcs", quoteShellArg(outRel) }
								for _, objRel in ipairs(objRelList) do
									table.insert(arParts, quoteShellArg(objRel))
								end
								linkCmd = table.concat(arParts, " ")
							else
								local lkParts = { compiler }
								for _, objRel in ipairs(objRelList) do
									table.insert(lkParts, quoteShellArg(objRel))
								end
								if linkFlags ~= "" then
									table.insert(lkParts, linkFlags:sub(2))
								end
								table.insert(lkParts, "-o " .. quoteShellArg(outRel))
								linkCmd = table.concat(lkParts, " ")
							end

							print("Running commands:")
							for _, item in ipairs(toCompile) do
								print(item.cmd)
								print("")
							end
							print(linkCmd)
							print("")

							for _, item in ipairs(toCompile) do
								os.mkdir(path.getdirectory(item.objAbs))
								if not executeShellInDir(workDir, item.cmd) then
									return false
								end
								cache[item.srcKey] = item.hash
								saveHashCache(cacheFile, cache)
							end

							if not runHooks(workDir, "pre-link", t.preLink) then
								return false
							end

							if not os.ishost("windows") and os.isfile(outAbs) then
								os.remove(outAbs)
							end
							if not executeShellInDir(workDir, linkCmd) then
								return false
							end

							cache[keyPfx .. "__link_flags__"] = linkSig
							saveHashCache(cacheFile, cache)

							if not runHooks(workDir, "post-build", t.postBuild) then
								return false
							end

							print("Compiled successfully!\n")
							anyWorkDone = true
						end
					end

					builtOutputs[t.name] = outRel
					lastOutput = outAbs
				end
			end
		end

		if useIncremental and not anyWorkDone then
			print("No changes detected. Recompilation not necessary.")
		end

		return true, lastOutput
	end


	function direct.findRunnableTarget(cfg, requestedName)
		for _, t in ipairs(cfg.targets) do
			if requestedName and requestedName ~= "" then
				if t.name:lower() == requestedName:lower() or (t.output and t.output:lower() == requestedName:lower()) then
					return t
				end
			elseif t.kind == "ConsoleApp" or t.kind == "WindowedApp" then
				return t
			end
		end
		return nil
	end


	function direct.runProject(cfg, runArgs, opts)
		opts = opts or {}
		local target = direct.findRunnableTarget(cfg, opts.target)
		if not target or (target.kind ~= "ConsoleApp" and target.kind ~= "WindowedApp") then
			io.stderr:write("Error: No runnable executable target configured.\n")
			return false
		end

		if not opts.skipBuild then
			local okBuild = direct.executeBuild(cfg, {
				forceRebuild = opts.forceRebuild,
				target       = target.name,
				mode         = opts.mode,
			})
			if not okBuild then
				return false
			end
		end

		applyEnvVars(cfg)
		local outRel = direct.resolveTargetOutputPath(cfg, target)
		local outAbs = path.isabsolute(outRel) and outRel or path.join(cfg.workDir, outRel)
		if not os.isfile(outAbs) then
			io.stderr:write(string.format("Error: Built executable not found at '%s'.\n", outRel))
			return false
		end

		local execPath = outRel
		if not os.ishost("windows") and not execPath:find("/", 1, true) then
			execPath = "./" .. execPath
		end

		local cmdParts = { quoteShellArg(execPath) }
		for _, arg in ipairs(runArgs or {}) do
			table.insert(cmdParts, quoteShellArg(arg))
		end

		local runDir = (target.debug and target.debug.workingDir and target.debug.workingDir ~= "")
			and (path.isabsolute(target.debug.workingDir) and target.debug.workingDir or path.join(cfg.workDir, target.debug.workingDir))
			or cfg.workDir

		return executeShellInDir(runDir, table.concat(cmdParts, " "))
	end


	function direct.enableWatch(workDir)
		workDir = path.getabsolute(workDir or os.getcwd())
		local objDir = path.join(workDir, direct.WATCHER_DIR, "obj")
		local ok, err = os.mkdir(objDir)
		if not ok then
			io.stderr:write("Failed to create incremental build directory: " .. tostring(err) .. "\n")
			return false
		end
		io.writefile(path.join(workDir, direct.WATCHER_DIR, "enabled"), "1\n")
		printf("Incremental builds enabled (%s/).", direct.WATCHER_DIR)
		return true
	end


	function direct.cleanWatcherCache(workDir)
		workDir = path.getabsolute(workDir or os.getcwd())
		local stateDir = path.join(workDir, direct.WATCHER_DIR)
		if not os.isdir(stateDir) then
			return true
		end
		for _, sub in ipairs({ "obj", "lib" }) do
			local pth = path.join(stateDir, sub)
			if os.isdir(pth) then os.rmdir(pth) end
		end
		local hf = path.join(stateDir, "hashes.txt")
		if os.isfile(hf) then os.remove(hf) end
		os.mkdir(path.join(stateDir, "obj"))
		return true
	end


	function direct.disableWatch(workDir)
		workDir = path.getabsolute(workDir or os.getcwd())
		local stateDir = path.join(workDir, direct.WATCHER_DIR)
		if os.isdir(stateDir) then
			os.rmdir(stateDir)
		end
		printf("Incremental builds disabled (%s/ removed).", direct.WATCHER_DIR)
		return true
	end


	function direct.cleanProject(cfg)
		local workDir = cfg.workDir
		local removed = false

		for _, t in ipairs(cfg.targets or {}) do
			if t.kind ~= "None" and t.kind ~= "Utility" then
				local outRel = direct.resolveTargetOutputPath(cfg, t)
				local outAbs = path.isabsolute(outRel) and outRel or path.join(workDir, outRel)
				if os.isfile(outAbs) then
					os.remove(outAbs)
					printf("Removed '%s'", outRel)
					removed = true
				end
			end
		end

		local stateDir = path.join(workDir, direct.WATCHER_DIR)
		if os.isdir(stateDir) then
			if os.isfile(path.join(stateDir, "enabled")) then
				local hadObjs = os.isdir(path.join(stateDir, "obj")) or os.isfile(path.join(stateDir, "hashes.txt"))
				direct.cleanWatcherCache(workDir)
				if hadObjs then
					printf("Cleaned incremental cache (%s/)", direct.WATCHER_DIR)
					removed = true
				end
			else
				os.rmdir(stateDir)
				printf("Cleaned build cache (%s/)", direct.WATCHER_DIR)
				removed = true
			end
		end

		if not removed then
			print("Nothing to clean.")
		end
		return true
	end
