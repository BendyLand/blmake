--
-- actions/blmake/blmake_schema.lua
-- Declarative `blmake.lua` loader, comment aligner, template generator,
-- and bidirectional translator between `blmake.lua` (`Build = { ... }`)
-- and the canonical `cmake-bns` project model (`state = { step1..step4 }`).
--

	local p = premake
	p.blmake = p.blmake or {}
	p.blmake.schema = {}
	local schema = p.blmake.schema


	schema.CONFIG_TABLE_NAMES = {
		"Build",
		"Full_build",
		"Simple_build",
		"Tiny_build",
		"Test_build",
		"Project",
	}

	local CPP_EXTS = {
		[".cpp"] = true, [".cc"] = true, [".cxx"] = true, [".c++"] = true,
		[".cp"] = true, [".C"] = true, [".ixx"] = true, [".cppm"] = true,
		[".mm"] = true, [".hpp"] = true, [".hh"] = true, [".hxx"] = true,
		[".H"] = true, [".h++"] = true,
	}

	local HEADER_EXTS = {
		[".h"] = true, [".hpp"] = true, [".hh"] = true, [".hxx"] = true,
		[".H"] = true, [".h++"] = true, [".inl"] = true, [".ipp"] = true,
	}

	local SOURCE_ONLY_EXTS = {
		[".c"] = true, [".cpp"] = true, [".cc"] = true, [".cxx"] = true,
		[".c++"] = true, [".cp"] = true, [".C"] = true, [".ixx"] = true,
		[".cppm"] = true, [".m"] = true, [".mm"] = true,
	}


	local function trim(s)
		if type(s) ~= "string" then
			return ""
		end
		return (s:match("^%s*(.-)%s*$"))
	end


	local function stripPrefix(str, prefix)
		if prefix ~= "" and str:sub(1, #prefix) == prefix then
			return trim(str:sub(#prefix + 1))
		end
		return str
	end


	local function stripTrailingSlashes(dir)
		dir = trim(dir or ""):gsub("\\", "/")
		while #dir > 1 and dir:sub(-1) == "/" do
			dir = dir:sub(1, -2)
		end
		if dir == "." or dir == "./" then
			return ""
		end
		if dir:sub(1, 2) == "./" then
			dir = dir:sub(3)
		end
		return dir
	end


	local function appendUnique(dst, item)
		if type(item) ~= "string" then
			return
		end
		item = trim(item)
		if item == "" then
			return
		end
		for i = 1, #dst do
			if dst[i] == item then
				return
			end
		end
		table.insert(dst, item)
	end


	local function appendList(dst, src, prefixToStrip)
		if type(src) == "string" then
			src = { src }
		end
		if type(src) ~= "table" then
			return
		end
		for i = 1, #src do
			local v = src[i]
			if type(v) == "string" then
				v = trim(v)
				if prefixToStrip and prefixToStrip ~= "" then
					v = stripPrefix(v, prefixToStrip)
				end
				appendUnique(dst, v)
			end
		end
	end


	local function getExtExact(fname)
		local base = path.getname(fname or "")
		local dot = base:match("^.*()%.")
		if not dot or dot == 1 then
			return nil
		end
		return base:sub(dot)
	end


	function schema.hasCppExtension(fpath)
		local ext = getExtExact(fpath)
		return ext ~= nil and CPP_EXTS[ext] == true
	end


	function schema.isHeaderExtension(fpath)
		local ext = getExtExact(fpath)
		return ext ~= nil and HEADER_EXTS[ext] == true
	end


	function schema.isCompilableSource(fpath)
		local ext = getExtExact(fpath)
		return ext ~= nil and SOURCE_ONLY_EXTS[ext] == true
	end


	local function wildcardToPattern(pat)
		local out = { "^" }
		local i = 1
		local n = #pat
		while i <= n do
			local c = pat:sub(i, i)
			if c == "*" then
				if pat:sub(i + 1, i + 1) == "*" then
					table.insert(out, ".*")
					i = i + 2
				else
					table.insert(out, "[^/]*")
					i = i + 1
				end
			elseif c == "?" then
				table.insert(out, "[^/]")
				i = i + 1
			elseif c:match("[%^%$%(%)%%%.%[%]%+%-]") then
				table.insert(out, "%" .. c)
				i = i + 1
			else
				table.insert(out, c)
				i = i + 1
			end
		end
		table.insert(out, "$")
		return table.concat(out)
	end


	function schema.wildcardMatch(pat, text)
		if pat == text then
			return true
		end
		local luaPat = wildcardToPattern(pat:gsub("\\", "/"))
		return text:gsub("\\", "/"):match(luaPat) ~= nil
	end


	local function isExcluded(relPath, excludeList)
		local fname = path.getname(relPath)
		for _, pat in ipairs(excludeList or {}) do
			if pat ~= "" then
				if relPath == pat or fname == pat
					or schema.wildcardMatch(pat, relPath)
					or schema.wildcardMatch(pat, fname)
				then
					return true
				end
			end
		end
		return false
	end


	local function isIgnoredBuildPath(relFromWorkDir)
		for seg in relFromWorkDir:gmatch("[^/]+") do
			if seg:sub(1, 1) == "." or seg == "build" or seg == "obj" or seg == "CMakeFiles" then
				return true
			end
		end
		return false
	end


---
-- Expand a list of `files` / `sources` patterns (relative to `workDir` and optional `srcDir`)
-- into concrete compilable file paths relative to `workDir`, plus Premake-compatible file globs.
---
	function schema.resolveFiles(workDir, rawFiles, srcDir, excludeList, isCppHint)
		local expandedSources = {}
		local premakeGlobs = {}
		local baseDir = (srcDir ~= "") and path.join(workDir, srcDir) or workDir

		for _, rawEntry in ipairs(rawFiles or {}) do
			local entry = trim(rawEntry):gsub("\\", "/")
			if entry:sub(1, 2) == "./" then
				entry = entry:sub(3)
			end
			if entry ~= "" then
				local entryInSrc = entry
				if srcDir ~= "" and entry:sub(1, #srcDir + 1) == (srcDir .. "/") then
					entryInSrc = entry:sub(#srcDir + 2)
				end

				local fullRelPattern = (srcDir ~= "" and not path.isabsolute(entry) and entry == entryInSrc)
					and (srcDir .. "/" .. entryInSrc)
					or entry

				local hasGlob = (entryInSrc:find("*", 1, true) ~= nil) or (entryInSrc:find("?", 1, true) ~= nil)
				local checkAbs = path.isabsolute(fullRelPattern) and fullRelPattern or path.join(workDir, fullRelPattern)

				if not hasGlob and os.isdir(checkAbs) then
					local dirPrefix = stripTrailingSlashes(fullRelPattern)
					local pfx = (dirPrefix == "") and "" or (dirPrefix .. "/")
					local exts = isCppHint
						and { "**.cpp", "**.cc", "**.cxx", "**.c", "**.hpp", "**.hh", "**.hxx", "**.h" }
						or { "**.c", "**.h" }
					for _, ge in ipairs(exts) do
						appendUnique(premakeGlobs, pfx .. ge)
					end
					local matched = os.matchfiles(path.join(checkAbs, "**"))
					table.sort(matched)
					for _, absMatch in ipairs(matched) do
						local relWork = path.getrelative(workDir, absMatch)
						local relBase = path.getrelative(baseDir, absMatch)
						if not isIgnoredBuildPath(relWork)
							and schema.isCompilableSource(relWork)
							and not isExcluded(relBase, excludeList)
							and not isExcluded(relWork, excludeList)
						then
							appendUnique(expandedSources, relWork)
						end
					end
				elseif not hasGlob then
					if not isExcluded(entryInSrc, excludeList) and not isExcluded(fullRelPattern, excludeList) then
						appendUnique(premakeGlobs, fullRelPattern)
						if not schema.isHeaderExtension(fullRelPattern) then
							appendUnique(expandedSources, fullRelPattern)
						end
					end
				else
					appendUnique(premakeGlobs, fullRelPattern)
					-- Companion header glob for IDE project generation when user wrote `*.cpp` or `src/**.cpp`
					if fullRelPattern:sub(-4) == ".cpp" then
						local hdrGlobHpp = fullRelPattern:sub(1, -5) .. ".hpp"
						local hdrGlobH   = fullRelPattern:sub(1, -5) .. ".h"
						if #os.matchfiles(path.join(workDir, hdrGlobHpp)) > 0 then
							appendUnique(premakeGlobs, hdrGlobHpp)
						end
						if #os.matchfiles(path.join(workDir, hdrGlobH)) > 0 then
							appendUnique(premakeGlobs, hdrGlobH)
						end
					elseif fullRelPattern:sub(-2) == ".c" then
						local hdrGlobH = fullRelPattern:sub(1, -3) .. ".h"
						if #os.matchfiles(path.join(workDir, hdrGlobH)) > 0 then
							appendUnique(premakeGlobs, hdrGlobH)
						end
					end

					local searchMask = path.isabsolute(fullRelPattern)
						and fullRelPattern
						or path.join(workDir, fullRelPattern)
					local matched = os.matchfiles(searchMask)
					table.sort(matched)
					for _, absMatch in ipairs(matched) do
						local relWork = path.getrelative(workDir, absMatch)
						local relBase = path.getrelative(baseDir, absMatch)
						if not isIgnoredBuildPath(relWork)
							and not schema.isHeaderExtension(relWork)
							and not isExcluded(relBase, excludeList)
							and not isExcluded(relWork, excludeList)
						then
							appendUnique(expandedSources, relWork)
						end
					end
				end
			end
		end

		return expandedSources, premakeGlobs
	end


	local function normalizeOptimization(opt)
		opt = trim(opt or "")
		if opt == "" then
			return ""
		end
		if opt:sub(1, 1) == "-" then
			return opt
		end
		if opt:sub(1, 1) == "O" or opt:sub(1, 1) == "o" then
			return "-O" .. opt:sub(2)
		end
		if opt == "0" or opt == "1" or opt == "2" or opt == "3"
			or opt == "s" or opt == "g" or opt == "z" or opt == "fast"
		then
			return "-O" .. opt
		end
		return opt
	end


	local function normalizeLto(val)
		if val == true then
			return "-flto"
		elseif val == false or val == nil then
			return ""
		elseif type(val) == "string" then
			local v = trim(val)
			local low = v:lower()
			if low == "true" or low == "on" then
				return "-flto"
			elseif low == "" or low == "false" or low == "off" then
				return ""
			else
				return (v:sub(1, 1) == "-") and v or ("-f" .. v)
			end
		end
		return ""
	end


	local function normalizeTargetType(rawType)
		local low = trim(rawType or "exe"):lower()
		if low == "" then
			low = "exe"
		end
		local steps = p.init and p.init.steps
		local kind = (steps and steps.TARGET_TYPES[low]) or "ConsoleApp"
		local canonicalRaw = "exe"
		if kind == "WindowedApp" then canonicalRaw = "gui"
		elseif kind == "StaticLib" then canonicalRaw = "static_lib"
		elseif kind == "SharedLib" then canonicalRaw = "shared_lib"
		elseif kind == "None" then canonicalRaw = "header_only"
		elseif kind == "Utility" then canonicalRaw = "custom"
		end
		return canonicalRaw, kind
	end


	local function inferToolsetFromCompiler(compiler)
		local low = trim(compiler or ""):lower()
		if low == "" then
			return nil
		end
		if low:find("cosmocc", 1, true) then
			return "cosmocc"
		elseif low:find("emcc", 1, true) or low:find("em++", 1, true) then
			return "emcc"
		elseif low:find("clang", 1, true) then
			return "clang"
		elseif low:find("g++", 1, true) or low:find("gcc", 1, true) then
			return "gcc"
		elseif low == "cl" or low == "cl.exe" or low:find("msvc", 1, true) then
			return "msc"
		end
		return nil
	end


	local function normalizeLanguageAndStd(rawStd, isCppHint)
		local s = stripPrefix(trim(rawStd or ""), "-std="):lower()
		if s ~= "" and s:match("^%d+$") then
			s = (isCppHint and "c++" or "c") .. s
		end

		local steps = p.init and p.init.steps
		if s ~= "" and steps and steps.LANGUAGES[s] then
			local info = steps.LANGUAGES[s]
			local langKey = s
			if langKey == "cpp" or langKey == "cxx" or langKey == "c++" then
				langKey = "c++20"
			elseif langKey == "c" then
				langKey = "c17"
			end
			return s, langKey, info.language, info.cdialect, info.cppdialect
		end

		if isCppHint then
			return (s ~= "" and s or ""), "c++20", "C++", nil, (s == "" and "C++20" or "C++20")
		else
			return (s ~= "" and s or ""), "c17", "C", (s == "" and "C17" or "C17"), nil
		end
	end


	local function normalizeHookCommands(rawVal)
		local list = {}
		if type(rawVal) == "string" then
			local v = trim(rawVal)
			if v ~= "" then
				table.insert(list, v)
			end
		elseif type(rawVal) == "table" then
			for i = 1, #rawVal do
				if type(rawVal[i]) == "string" and trim(rawVal[i]) ~= "" then
					table.insert(list, trim(rawVal[i]))
				end
			end
		end
		return list
	end


	function schema.hookToShellCommand(cmd)
		cmd = trim(cmd or "")
		if cmd == "" then
			return ""
		end
		-- If already contains spaces or portable tokens like {COPYDIR}, keep as-is
		if cmd:find("%s") or cmd:sub(1, 1) == "{" then
			return cmd
		end
		if cmd:sub(-3) == ".sh" then return "bash " .. cmd end
		if cmd:sub(-3) == ".py" then return "python3 " .. cmd end
		if cmd:sub(-3) == ".rb" then return "ruby " .. cmd end
		if cmd:sub(-4) == ".lua" then return "lua " .. cmd end
		if cmd:sub(-4) == ".ps1" then return "pwsh -File " .. cmd end
		if not cmd:find("/", 1, true) and not cmd:find("\\", 1, true) then
			return cmd
		end
		if os.ishost("windows") then
			return cmd
		end
		if cmd:sub(1, 1) ~= "/" and cmd:sub(1, 2) ~= "./" then
			return "./" .. cmd
		end
		return cmd
	end


	local function parseWarnings(rawWarnings, explicitFatal)
		local warnFlags = {}
		local premakeLevel = nil
		local fatal = (explicitFatal == true)

		if type(rawWarnings) == "string" then
			local low = trim(rawWarnings):lower()
			local steps = p.init and p.init.steps
			if steps and steps.WARNINGS[low] then
				premakeLevel = steps.WARNINGS[low]
				if premakeLevel == "Extra" then
					warnFlags = { "all", "extra" }
				elseif premakeLevel == "High" then
					warnFlags = { "all" }
				elseif premakeLevel == "Everything" then
					warnFlags = { "all", "extra", "pedantic" }
				end
			elseif low ~= "" then
				appendList(warnFlags, { rawWarnings }, "-W")
			end
		elseif type(rawWarnings) == "table" then
			appendList(warnFlags, rawWarnings, "-W")
			local hasAll, hasExtra, hasPedantic = false, false, false
			for _, w in ipairs(warnFlags) do
				local wl = w:lower()
				if wl == "all" then hasAll = true
				elseif wl == "extra" then hasExtra = true
				elseif wl == "pedantic" or wl == "everything" then hasPedantic = true
				elseif wl == "error" then fatal = true
				elseif wl == "none" or wl == "no" or wl == "off" then premakeLevel = "Off"
				end
			end
			if not premakeLevel then
				if hasPedantic then premakeLevel = "Everything"
				elseif hasExtra then premakeLevel = "Extra"
				elseif hasAll then premakeLevel = "High"
				elseif #warnFlags > 0 then premakeLevel = "Default"
				end
			end
		end

		return warnFlags, premakeLevel, fatal
	end


	local function parsePlatformOverrides(rawPlatforms)
		local out = { windows = {}, linux = {}, macos = {} }
		if type(rawPlatforms) ~= "table" then
			return out
		end
		local keyAliases = {
			windows = "windows", win32 = "windows", win64 = "windows",
			linux = "linux",
			macos = "macos", macosx = "macos", darwin = "macos", osx = "macos", mac = "macos",
		}
		for k, blk in pairs(rawPlatforms) do
			local canon = type(k) == "string" and keyAliases[k:lower()] or nil
			if canon and type(blk) == "table" then
				local dst = out[canon]
				dst.defines = dst.defines or {}
				dst.libs = dst.libs or {}
				dst.flags = dst.flags or {}
				dst.linkerFlags = dst.linkerFlags or {}
				dst.exclude = dst.exclude or {}
				appendList(dst.defines, blk.defines, "-D")
				appendList(dst.libs, blk.libs, "-l")
				appendList(dst.libs, blk.links, "-l")
				appendList(dst.libs, blk.dependencies, "-l")
				appendList(dst.flags, blk.flags)
				appendList(dst.flags, blk.compiler_flags)
				appendList(dst.linkerFlags, blk.linker_flags)
				appendList(dst.linkerFlags, blk.ldflags)
				appendList(dst.exclude, blk.exclude)
				appendList(dst.exclude, blk.exclude_sources)
			end
		end
		return out
	end


---
-- Determine whether a `.lua` file is a declarative `blmake.lua` config
-- (as opposed to an imperative Premake5 `workspace "..."` / `solution "..."` script).
---
	function schema.isBlmakeScript(filePath)
		if not filePath or filePath == "" then
			return false
		end
		local base = path.getname(filePath):lower()
		if base == "blmake.lua" or base == "build.cfg.lua" then
			return true
		end
		if not path.hasextension(filePath, ".lua") or not os.isfile(filePath) then
			return false
		end
		local content = io.readfile(filePath)
		if not content then
			return false
		end
		-- Strip comments before checking heuristics
		local stripped = content:gsub("%-%-%[%[.-%]%]", ""):gsub("%-%-[^\n]*", "")
		if stripped:match("%f[%w_]workspace%s*[\"'%(%{]") or stripped:match("%f[%w_]solution%s*[\"'%(%{]") then
			return false
		end
		for _, tblName in ipairs(schema.CONFIG_TABLE_NAMES) do
			if stripped:match("%f[%w_]" .. tblName .. "%s*=") then
				return true
			end
		end
		if stripped:match("%f[%w_]Targets%s*=") then
			return true
		end
		if stripped:match("%f[%w_]return%s*%{") and (stripped:match("%f[%w_]targets%s*=") or stripped:match("%f[%w_]files%s*=")) then
			return true
		end
		return false
	end


	local function sanitizeIdentifier(raw)
		local s = tostring(raw or ""):gsub("[^%w_%-]", "_")
		if s == "" then
			return "app"
		end
		return s
	end


	local function buildTargetFromTables(workDir, rootTbl, tgtTbl, defaultName, idx)
		local function pickField(key1, key2)
			if tgtTbl[key1] ~= nil then return tgtTbl[key1] end
			if key2 and tgtTbl[key2] ~= nil then return tgtTbl[key2] end
			if tgtTbl ~= rootTbl then
				if rootTbl[key1] ~= nil then return rootTbl[key1] end
				if key2 and rootTbl[key2] ~= nil then return rootTbl[key2] end
			end
			return nil
		end

		local t = {}
		local rawType, kind = normalizeTargetType(tgtTbl.type or tgtTbl.kind or (tgtTbl == rootTbl and (rootTbl.type or rootTbl.kind)) or "exe")
		t.rawType = rawType
		t.kind = kind

		t.compiler = trim(tostring(pickField("compiler") or ""))
		local rawStd = tostring(pickField("std", "lang") or "")
		t.srcDir = stripTrailingSlashes(tostring(tgtTbl.src_dir or (tgtTbl == rootTbl and rootTbl.src_dir) or ""))
		t.outDir = stripTrailingSlashes(tostring(pickField("out_dir") or ""))
		t.output = trim(tostring(tgtTbl.output or ""))

		local meta = (type(tgtTbl.project_metadata) == "table" and tgtTbl.project_metadata)
			or (tgtTbl == rootTbl and type(rootTbl.project_metadata) == "table" and rootTbl.project_metadata)
			or {}

		local rawName = trim(tostring(tgtTbl.name or meta.name or ""))
		if rawName == "" then
			if t.output ~= "" then
				rawName = path.getbasename(t.output)
			elseif idx == 1 then
				rawName = defaultName
			else
				rawName = string.format("target_%d", idx)
			end
		end
		t.name = rawName
		if t.output == "" and tgtTbl == rootTbl then
			t.output = rawName
		end

		t.exclude = {}
		if tgtTbl ~= rootTbl then
			appendList(t.exclude, rootTbl.exclude)
			appendList(t.exclude, rootTbl.exclude_files)
		end
		appendList(t.exclude, tgtTbl.exclude)
		appendList(t.exclude, tgtTbl.exclude_files)

		local rawFiles = {}
		appendList(rawFiles, tgtTbl.files)
		appendList(rawFiles, tgtTbl.sources)

		-- Infer C vs C++ before expanding directories
		local cppHint = false
		if t.compiler:find("++", 1, true) then
			cppHint = true
		elseif rawStd:lower():find("++", 1, true) or rawStd:lower():find("cpp", 1, true) or rawStd:lower():find("cxx", 1, true) then
			cppHint = true
		else
			for _, rf in ipairs(rawFiles) do
				if schema.hasCppExtension(rf) then
					cppHint = true
					break
				end
			end
		end

		t.expandedSources, t.premakeSources = schema.resolveFiles(workDir, rawFiles, t.srcDir, t.exclude, cppHint)
		t.rawFiles = rawFiles

		if not cppHint then
			for _, sf in ipairs(t.expandedSources) do
				if schema.hasCppExtension(sf) then
					cppHint = true
					break
				end
			end
		end

		-- If neither C nor C++ sources exist yet and std is numeric (e.g. "20"), assume C++ unless compiler is gcc/clang
		if not cppHint and #t.expandedSources == 0 and t.compiler ~= "gcc" and t.compiler ~= "clang" then
			if rawStd == "" or rawStd == "11" or rawStd == "14" or rawStd == "17" or rawStd == "20" or rawStd == "23" or rawStd == "26" then
				cppHint = true
			end
		end

		t.isCpp = cppHint
		if t.compiler == "" then
			if os.ishost("macosx") then
				t.compiler = t.isCpp and "clang++" or "clang"
			else
				t.compiler = t.isCpp and "g++" or "gcc"
			end
		end

		-- Extract `-std=...` from `lang_exts` if `std` wasn't explicitly set
		local langExts = {}
		if tgtTbl ~= rootTbl then appendList(langExts, rootTbl.lang_exts) end
		appendList(langExts, tgtTbl.lang_exts)

		local extraFlagsFromLangExts = {}
		for _, ext in ipairs(langExts) do
			if ext:sub(1, 5) == "-std=" then
				if rawStd == "" then
					rawStd = ext:sub(6)
				end
			else
				appendUnique(extraFlagsFromLangExts, ext)
			end
		end

		t.stdVer, t.langKey, t.language, t.cdialect, t.cppdialect = normalizeLanguageAndStd(rawStd, t.isCpp)
		t.stdExplicit = (trim(rawStd) ~= "")

		t.includeDirs = {}
		if tgtTbl ~= rootTbl then
			appendList(t.includeDirs, rootTbl.include_dirs, "-I")
			appendList(t.includeDirs, rootTbl.includes, "-I")
		end
		appendList(t.includeDirs, tgtTbl.include_dirs, "-I")
		appendList(t.includeDirs, tgtTbl.includes, "-I")

		local expTbl = type(tgtTbl.export) == "table" and tgtTbl.export or {}
		t.publicIncludes = {}
		appendList(t.publicIncludes, tgtTbl.public_includes, "-I")
		appendList(t.publicIncludes, expTbl.includes, "-I")
		appendList(t.publicIncludes, expTbl.public_includes, "-I")

		t.publicDefines = {}
		appendList(t.publicDefines, tgtTbl.public_defines, "-D")
		appendList(t.publicDefines, expTbl.defines, "-D")
		appendList(t.publicDefines, expTbl.public_defines, "-D")

		t.systemIncludes = {}
		appendList(t.systemIncludes, tgtTbl.system_includes, "-I")
		appendList(t.systemIncludes, tgtTbl.external_includes, "-I")

		t.defines = {}
		if tgtTbl ~= rootTbl then
			appendList(t.defines, rootTbl.defines, "-D")
			appendList(t.defines, rootTbl.preproc_opts, "-D")
		end
		appendList(t.defines, tgtTbl.defines, "-D")
		appendList(t.defines, tgtTbl.preproc_opts, "-D")

		t.libDirs = {}
		if tgtTbl ~= rootTbl then
			appendList(t.libDirs, rootTbl.lib_dirs, "-L")
			appendList(t.libDirs, rootTbl.linker_opts, "-L")
		end
		appendList(t.libDirs, tgtTbl.lib_dirs, "-L")
		appendList(t.libDirs, tgtTbl.linker_opts, "-L")

		t.libs = {}
		if tgtTbl ~= rootTbl then
			appendList(t.libs, rootTbl.libs, "-l")
			appendList(t.libs, rootTbl.dependencies, "-l")
			appendList(t.libs, rootTbl.links, "-l")
		end
		appendList(t.libs, tgtTbl.libs, "-l")
		appendList(t.libs, tgtTbl.dependencies, "-l")
		appendList(t.libs, tgtTbl.links, "-l")

		t.linkerFlags = {}
		if tgtTbl ~= rootTbl then
			appendList(t.linkerFlags, rootTbl.linker_flags)
			appendList(t.linkerFlags, rootTbl.ldflags)
		end
		appendList(t.linkerFlags, tgtTbl.linker_flags)
		appendList(t.linkerFlags, tgtTbl.ldflags)

		t.frameworkPaths = {}
		if tgtTbl ~= rootTbl then appendList(t.frameworkPaths, rootTbl.framework_paths, "-F") end
		appendList(t.frameworkPaths, tgtTbl.framework_paths, "-F")

		t.frameworks = {}
		if tgtTbl ~= rootTbl then appendList(t.frameworks, rootTbl.frameworks, "-framework ") end
		appendList(t.frameworks, tgtTbl.frameworks, "-framework ")

		local rawWarn = tgtTbl.warnings ~= nil and tgtTbl.warnings or (tgtTbl ~= rootTbl and rootTbl.warnings or nil)
		local rawFatal = tgtTbl.warnings_as_errors ~= nil and tgtTbl.warnings_as_errors or (tgtTbl ~= rootTbl and rootTbl.warnings_as_errors or false)
		t.warnings, t.premakeWarnings, t.warningsAsErrors = parseWarnings(rawWarn, rawFatal)

		t.flags = {}
		if tgtTbl ~= rootTbl then
			appendList(t.flags, rootTbl.flags)
			appendList(t.flags, rootTbl.compiler_flags)
			appendList(t.flags, rootTbl.custom_flags)
			appendList(t.flags, rootTbl.platform_opts)
		end
		appendList(t.flags, tgtTbl.flags)
		appendList(t.flags, tgtTbl.compiler_flags)
		appendList(t.flags, extraFlagsFromLangExts)
		appendList(t.flags, tgtTbl.custom_flags)
		appendList(t.flags, tgtTbl.platform_opts)

		t.sanitizers = {}
		if tgtTbl ~= rootTbl then appendList(t.sanitizers, rootTbl.sanitizers) end
		appendList(t.sanitizers, tgtTbl.sanitizers)

		t.optimization = normalizeOptimization(tostring(pickField("optimization") or ""))
		t.lto = normalizeLto(pickField("lto"))
		t.profiling = trim(tostring(pickField("profiling") or ""))
		t.buildType = trim(tostring(pickField("build_type") or ""))

		local dbgVal = pickField("debugging")
		t.debugging = (dbgVal == true)
		t.debuggingExplicit = (type(dbgVal) == "boolean")

		local hooksTbl = type(tgtTbl.hooks) == "table" and tgtTbl.hooks
			or (tgtTbl == rootTbl and type(rootTbl.hooks) == "table" and rootTbl.hooks)
			or {}
		t.preBuild  = normalizeHookCommands(tgtTbl.pre_build or hooksTbl.pre_build)
		t.preLink   = normalizeHookCommands(tgtTbl.pre_link or hooksTbl.pre_link)
		t.postBuild = normalizeHookCommands(tgtTbl.post_build or hooksTbl.post_build)

		t.platforms = parsePlatformOverrides(tgtTbl.platforms)

		local dbgCfg = type(tgtTbl.debug) == "table" and tgtTbl.debug or {}
		t.debug = {
			workingDir = trim(tostring(dbgCfg.working_dir or "")),
			command    = trim(tostring(dbgCfg.command or "")),
			args       = {},
			env        = {},
		}
		appendList(t.debug.args, dbgCfg.args)
		appendList(t.debug.env, dbgCfg.env)

		t.pchHeader = trim(tostring(tgtTbl.pch_header or ""))
		t.pchSource = trim(tostring(tgtTbl.pch_source or ""))

		return t
	end


---
-- Evaluate a `blmake.lua` source string in `workDir` into a normalized `BlmakeConfig`.
---
	function schema.loadConfigFromString(source, workDir, virtualPath)
		workDir = path.getabsolute(workDir or os.getcwd())
		local absPath = virtualPath and path.getabsolute(virtualPath) or path.join(workDir, "blmake.lua")
		if not source then
			return nil, string.format("Failed to read '%s'.", absPath)
		end

		local env = {
			assert   = assert,
			error    = error,
			iif      = iif,
			io       = io,
			ipairs   = ipairs,
			math     = math,
			next     = next,
			os       = os,
			pairs    = pairs,
			path     = path,
			pcall    = pcall,
			print    = print,
			printf   = printf,
			select   = select,
			string   = string,
			table    = table,
			tonumber = tonumber,
			tostring = tostring,
			type     = type,
			unpack   = table.unpack,
			utf8     = utf8,
			xpcall   = xpcall,
			HOST_OS   = os.host(),
			HOST_ARCH = (os.hostarch and os.hostarch()) or "x86_64",
		}
		env._G = env

		local chunk, loadErr = load(source, "@" .. absPath, "t", env)
		if not chunk then
			return nil, string.format("Failed to load config: %s", tostring(loadErr))
		end

		local prevDir = os.getcwd()
		os.chdir(workDir)
		local okRun, returnedVal = pcall(chunk)
		os.chdir(prevDir)

		if not okRun then
			return nil, string.format("Failed to load config: %s", tostring(returnedVal))
		end

		local rootTbl = nil
		local tableName = nil

		for _, name in ipairs(schema.CONFIG_TABLE_NAMES) do
			if type(env[name]) == "table" then
				rootTbl = env[name]
				tableName = name
				break
			end
		end

		if not rootTbl and type(env.Targets) == "table" then
			rootTbl = { targets = env.Targets }
			tableName = "Targets"
		elseif not rootTbl and type(returnedVal) == "table" then
			rootTbl = returnedVal
			tableName = "return"
		end

		if not rootTbl then
			return nil, "No valid config table found in " .. path.getname(absPath) .. " (expected 'Build')."
		end

		local dirDefaultName = sanitizeIdentifier(path.getname(workDir))
		local meta = type(rootTbl.project_metadata) == "table" and rootTbl.project_metadata or {}

		local cfg = {
			configPath    = absPath,
			workDir       = workDir,
			tableName     = tableName,
			name          = trim(tostring(meta.name or rootTbl.workspace or rootTbl.name or "")),
			version       = trim(tostring(meta.version or rootTbl.version or "")),
			author        = trim(tostring(meta.author or "")),
			backend       = trim(tostring(rootTbl.backend or "")),
			outDir        = stripTrailingSlashes(tostring(rootTbl.out_dir or "")),
			buildDir      = stripTrailingSlashes(tostring(rootTbl.build_dir or "")),
			modes         = {},
			archs         = {},
			envVars       = {},
			subprojects   = {},
			platforms     = parsePlatformOverrides(rootTbl.platforms),
			targets       = {},
			isMultiTarget = false,
		}

		appendList(cfg.modes, rootTbl.modes)
		appendList(cfg.archs, rootTbl.archs)
		appendList(cfg.subprojects, rootTbl.subprojects)

		if type(rootTbl.env_vars) == "table" then
			local envKeys = {}
			for k, _ in pairs(rootTbl.env_vars) do
				if type(k) == "string" and trim(k) ~= "" then
					table.insert(envKeys, k)
				end
			end
			table.sort(envKeys)
			for _, k in ipairs(envKeys) do
				local v = rootTbl.env_vars[k]
				if v ~= nil then
					table.insert(cfg.envVars, { key = trim(k), value = tostring(v) })
				end
			end
		end

		local rawTargets = (type(rootTbl.targets) == "table" and #rootTbl.targets > 0) and rootTbl.targets
			or (type(env.Targets) == "table" and #env.Targets > 0 and env.Targets)
			or nil

		if rawTargets then
			cfg.isMultiTarget = (#rawTargets > 1) or (rootTbl.targets ~= nil) or (env.Targets ~= nil)
			for i, rt in ipairs(rawTargets) do
				if type(rt) == "table" then
					table.insert(cfg.targets, buildTargetFromTables(workDir, rootTbl, rt, dirDefaultName, i))
				end
			end
		else
			table.insert(cfg.targets, buildTargetFromTables(workDir, rootTbl, rootTbl, dirDefaultName, 1))
		end

		if #cfg.targets == 0 then
			return nil, "No targets configured in " .. path.getname(absPath) .. "."
		end

		if cfg.name == "" then
			if not cfg.isMultiTarget and cfg.targets[1].output ~= "" then
				cfg.name = path.getbasename(cfg.targets[1].output)
			else
				cfg.name = cfg.targets[1].name ~= "" and cfg.targets[1].name or dirDefaultName
			end
		end
		if cfg.version == "" then
			cfg.version = "0.1.0"
		end

		cfg.toolset = inferToolsetFromCompiler(rootTbl.compiler or cfg.targets[1].compiler)

		return cfg, nil
	end


---
-- Load and evaluate a `blmake.lua` configuration file into a normalized `BlmakeConfig`.
---
	function schema.loadConfig(filePath)
		local absPath = path.getabsolute(filePath or "blmake.lua")
		if not os.isfile(absPath) then
			return nil, string.format("Configuration file '%s' not found.", tostring(filePath))
		end
		local source = io.readfile(absPath)
		if not source then
			return nil, string.format("Failed to read '%s'.", absPath)
		end
		return schema.loadConfigFromString(source, path.getdirectory(absPath), absPath)
	end


---
-- Synthesize an in-memory `BlmakeConfig` from canonical wizard/TOML `state`.
---
	function schema.configFromState(state, workDir, virtualPath)
		workDir = path.getabsolute(workDir or os.getcwd())
		local rendered = schema.renderFromState(state, "full", { workDir = workDir })
		return schema.loadConfigFromString(rendered, workDir, virtualPath or path.join(workDir, "blmake.lua"))
	end


---
-- Convert a loaded `BlmakeConfig` into the canonical `cmake-bns` wizard/backend state
-- (`{ step1, step2, step3, step4 }`) so Premake's oven, `gmake`, `ninja`, `vs2022`,
-- `xcode4`, `compilecommands`, `edit`, and `toml` exporters work directly!
---
	function schema.toWizardState(cfg)
		local steps = p.init and p.init.steps
		local modes = {}
		if #cfg.modes > 0 then
			for _, m in ipairs(cfg.modes) do
				local mapped = (steps and steps.MODES[m:lower()]) or m
				appendUnique(modes, mapped)
			end
		else
			local bt = (cfg.targets[1] and cfg.targets[1].buildType or ""):lower()
			if bt ~= "" and steps and steps.MODES[bt] then
				appendUnique(modes, steps.MODES[bt])
				if bt ~= "debug" then appendUnique(modes, "Debug") end
				if bt ~= "release" then appendUnique(modes, "Release") end
			else
				modes = { "Debug", "Release" }
			end
		end

		local archs = {}
		if #cfg.archs > 0 then
			for _, a in ipairs(cfg.archs) do
				local mapped = (steps and steps.ARCHS[a:lower()]) or a
				appendUnique(archs, mapped)
			end
		else
			local hostKey = (steps and steps.detectHostArchKey and steps.detectHostArchKey()) or "x86_64"
			local mapped = (steps and steps.ARCHS[hostKey]) or "x86_64"
			archs = { mapped }
		end

		local buildDir = cfg.buildDir ~= "" and cfg.buildDir
			or (cfg.outDir ~= "" and cfg.outDir)
			or "build"

		local step1Targets = {}
		local exports = {}
		local deps = {}
		local targetOverrides = {}
		local hooks = {}
		local debugTbl = {}

		local anyLto = false
		local anyFatal = false
		local wsWarnings = nil
		local wsSanitizers = {}

		for _, t in ipairs(cfg.targets) do
			local sourcesForPremake = (#t.premakeSources > 0) and t.premakeSources or t.rawFiles
			local tName = t.name
			local targetNameOverride = (t.output ~= "" and path.getbasename(t.output) ~= tName)
				and path.getbasename(t.output)
				or nil

			table.insert(step1Targets, {
				name       = tName,
				targetName = targetNameOverride,
				rawType    = t.rawType,
				kind       = t.kind,
				langKey    = t.langKey,
				language   = t.language,
				cdialect   = t.cdialect,
				cppdialect = t.cppdialect,
				sources    = sourcesForPremake,
				includes   = t.includeDirs,
			})

			if #t.publicIncludes > 0 or #t.publicDefines > 0 then
				exports[tName] = {
					publicIncludes = t.publicIncludes,
					publicDefines  = t.publicDefines,
				}
			end

			local allLinks = {}
			appendList(allLinks, t.libs)
			local macLinks = {}
			appendList(macLinks, t.platforms.macos and t.platforms.macos.libs or {})
			for _, fw in ipairs(t.frameworks) do
				local fwEntry = fw:sub(-10) == ".framework" and fw or (fw .. ".framework")
				appendUnique(macLinks, fwEntry)
			end

			deps[tName] = {
				links          = allLinks,
				systemIncludes = t.systemIncludes,
				libDirs        = t.libDirs,
				windowsLinks   = (t.platforms.windows and t.platforms.windows.libs) or {},
				linuxLinks     = (t.platforms.linux and t.platforms.linux.libs) or {},
				macosLinks     = macLinks,
			}

			local cflags = {}
			appendList(cflags, t.flags)
			if t.profiling ~= "" then appendUnique(cflags, t.profiling) end
			for _, fp in ipairs(t.frameworkPaths) do
				appendUnique(cflags, "-F" .. fp)
			end

			local lflags = {}
			appendList(lflags, t.linkerFlags)
			if t.profiling ~= "" then appendUnique(lflags, t.profiling) end
			for _, fp in ipairs(t.frameworkPaths) do
				appendUnique(lflags, "-F" .. fp)
			end

			targetOverrides[tName] = {
				defines        = t.defines,
				excludeSources = t.exclude,
				compilerFlags  = cflags,
				linkerFlags    = lflags,
				pchHeader      = (t.pchHeader ~= "") and t.pchHeader or nil,
				pchSource      = (t.pchSource ~= "") and t.pchSource or nil,
			}

			local preCmds, preLinkCmds, postCmds = {}, {}, {}
			for _, c in ipairs(t.preBuild)  do appendUnique(preCmds, schema.hookToShellCommand(c)) end
			for _, c in ipairs(t.preLink)   do appendUnique(preLinkCmds, schema.hookToShellCommand(c)) end
			for _, c in ipairs(t.postBuild) do appendUnique(postCmds, schema.hookToShellCommand(c)) end
			hooks[tName] = {
				preBuild  = preCmds,
				preLink   = preLinkCmds,
				postBuild = postCmds,
			}

			local dbgEnv = {}
			for _, ev in ipairs(cfg.envVars) do
				appendUnique(dbgEnv, ev.key .. "=" .. ev.value)
			end
			appendList(dbgEnv, t.debug.env)
			if t.kind == "ConsoleApp" or t.kind == "WindowedApp" then
				debugTbl[tName] = {
					workingDir = (t.debug.workingDir ~= "") and t.debug.workingDir or nil,
					command    = (t.debug.command ~= "") and t.debug.command or nil,
					args       = t.debug.args,
					env        = dbgEnv,
				}
			end

			if t.lto ~= "" then anyLto = true end
			if t.warningsAsErrors then anyFatal = true end
			if not wsWarnings and t.premakeWarnings then wsWarnings = t.premakeWarnings end
			for _, san in ipairs(t.sanitizers) do
				local mappedSan = (steps and steps.SANITIZERS[san:lower()]) or san
				appendUnique(wsSanitizers, mappedSan)
			end
		end

		local wsPlatforms = { windows = {}, linux = {}, macos = {} }
		for _, osKey in ipairs({ "windows", "linux", "macos" }) do
			local srcP = cfg.platforms[osKey] or {}
			local defs, excl, cfl, lfl = {}, {}, {}, {}
			appendList(defs, srcP.defines)
			appendList(excl, srcP.exclude)
			appendList(cfl, srcP.flags)
			appendList(lfl, srcP.linkerFlags)
			if #cfg.targets == 1 then
				local tp = cfg.targets[1].platforms[osKey] or {}
				appendList(defs, tp.defines)
				appendList(excl, tp.exclude)
				appendList(cfl, tp.flags)
				appendList(lfl, tp.linkerFlags)
			end
			wsPlatforms[osKey] = {
				defines        = defs,
				excludeSources = excl,
				compilerFlags  = cfl,
				linkerFlags    = lfl,
			}
		end

		return {
			step1 = {
				workspace = {
					name     = cfg.name,
					buildDir = buildDir,
					backend  = (cfg.backend ~= "") and cfg.backend or nil,
					modes    = modes,
					archs    = archs,
				},
				targets = step1Targets,
			},
			step2 = {
				exports     = exports,
				deps        = deps,
				subprojects = cfg.subprojects,
			},
			step3 = {
				compiler = {
					toolset          = cfg.toolset,
					warnings         = wsWarnings,
					warningsAsErrors = anyFatal,
					ltoInRelease     = anyLto,
					debugSanitizers  = wsSanitizers,
				},
				platforms       = wsPlatforms,
				targetOverrides = targetOverrides,
			},
			step4 = {
				debug = debugTbl,
				hooks = hooks,
			},
		}
	end


---
-- Load `blmake.lua` and return its canonical `cmake-bns` wizard state directly.
---
	function schema.loadState(filePath)
		local cfg, err = schema.loadConfig(filePath)
		if not cfg then
			return nil, err
		end
		return schema.toWizardState(cfg), cfg
	end


---
-- Align inline `--` Lua comments across contiguous blocks of commented lines
-- (exact port of `Blmake::align_lua_comments`).
---
	local function findInlineLuaComment(line)
		local firstNonSpace = line:find("[^ \t]")
		if not firstNonSpace then
			return nil
		end
		if line:sub(firstNonSpace, firstNonSpace + 1) == "--" then
			return nil
		end

		local inDouble = false
		local inSingle = false
		local i = firstNonSpace
		local n = #line
		while i < n do
			local c = line:sub(i, i)
			local prev = (i > 1) and line:sub(i - 1, i - 1) or ""
			if c == '"' and not inSingle and prev ~= "\\" then
				inDouble = not inDouble
			elseif c == "'" and not inDouble and prev ~= "\\" then
				inSingle = not inSingle
			elseif not inDouble and not inSingle and c == "-" and line:sub(i + 1, i + 1) == "-" then
				return i
			end
			i = i + 1
		end
		return nil
	end


	function schema.alignComments(content)
		local lines = {}
		local norm = (content or ""):gsub("\r\n", "\n")
		if norm:sub(-1) == "\n" then
			norm = norm:sub(1, -2)
		end
		for line in (norm .. "\n"):gmatch("([^\n]*)\n") do
			table.insert(lines, line)
		end

		local codeWidths = {}
		local codeParts = {}
		local commentParts = {}

		for idx = 1, #lines do
			local pos = findInlineLuaComment(lines[idx])
			if pos then
				local left = lines[idx]:sub(1, pos - 1):gsub("[ \t]+$", "")
				codeParts[idx] = left
				commentParts[idx] = lines[idx]:sub(pos)
				codeWidths[idx] = #left
			end
		end

		local i = 1
		while i <= #lines do
			if not codeWidths[i] then
				i = i + 1
			else
				local startIdx = i
				local maxW = 0
				while i <= #lines and codeWidths[i] do
					if codeWidths[i] > maxW then
						maxW = codeWidths[i]
					end
					i = i + 1
				end
				for j = startIdx, i - 1 do
					local pad = (maxW - codeWidths[j]) + 2
					lines[j] = codeParts[j] .. string.rep(" ", pad) .. commentParts[j]
				end
			end
		end

		return table.concat(lines, "\n") .. "\n"
	end


	local function quoteLua(s)
		s = tostring(s or ""):gsub("\\", "\\\\"):gsub('"', '\\"')
		return '"' .. s .. '"'
	end


	local function formatLuaList(items)
		if not items or #items == 0 then
			return "{}"
		end
		local parts = {}
		for i = 1, #items do
			parts[i] = quoteLua(items[i])
		end
		return "{" .. table.concat(parts, ", ") .. "}"
	end


	local function stripHeaderOnlyGlobs(sources)
		local out = {}
		for _, s in ipairs(sources or {}) do
			local ext = getExtExact(s)
			if not (ext and HEADER_EXTS[ext]) then
				appendUnique(out, s)
			end
		end
		return out
	end


	local function splitCommonSrcDir(sources, workDir)
		if #sources == 0 then
			if workDir and os.isdir(path.join(workDir, "src")) then
				return "src", {}
			end
			return "", {}
		end

		local allUnderSrc = true
		for _, s in ipairs(sources) do
			if s:sub(1, 4) ~= "src/" then
				allUnderSrc = false
				break
			end
		end

		if not allUnderSrc then
			return "", sources
		end

		local stripped = {}
		for _, s in ipairs(sources) do
			local sub = s:sub(5)
			-- Simplify `**.cpp` to `*.cpp` when there are no nested subdirectories under `src/`
			if workDir and sub:sub(1, 3) == "**." then
				local srcPath = path.join(workDir, "src")
				local subDirs = os.isdir(srcPath) and os.matchdirs(path.join(srcPath, "*")) or {}
				if #subDirs == 0 then
					sub = "*" .. sub:sub(3)
				end
			end
			appendUnique(stripped, sub)
		end
		return "src", stripped
	end


---
-- Auto-detect project defaults using `cmake-bns`'s existing TOML config, existing
-- CMake/Makefile/Meson importer (`buildscan`), or deep `#include` directory scanner!
---
	function schema.detectStateForGen(workDir, opts)
		opts = opts or {}
		workDir = path.getabsolute(workDir or os.getcwd())

		-- 1. If an existing TOML config is present (and not ignored), import it directly!
		if not opts.ignoreToml and p.init and p.init.loadTomlState then
			for _, cand in ipairs({ "blmake.toml", "cmake-bns.toml", "premake.toml" }) do
				local pth = path.join(workDir, cand)
				if os.isfile(pth) then
					local st = p.init.loadTomlState(pth)
					if st then
						return st, cand
					end
				end
			end
		end

		-- 2. Check for existing CMakeLists.txt / Makefile / meson.build / .vcxproj
		if not opts.ignoreBuildFiles and p.init and p.init.buildscan then
			local imported = p.init.buildscan.detect(workDir)
			if imported and imported.step1 then
				return imported, imported.sourceLabel or "existing build files"
			end
		end

		-- 3. Deep recursive C/C++ source & `#include` scanner
		if p.init and p.init.scanner then
			local scan = p.init.scanner.scanDirectory(workDir)
			if scan and scan.found then
				if scan.inferredState and scan.inferredState.step1 then
					return scan.inferredState, "directory scan"
				end
				local parsed = p.toml.parse(p.init.steps.renderStep1(scan))
				local s1 = p.init.steps.validateStep1(parsed)
				if s1 then
					return { step1 = s1, step2 = {}, step3 = {}, step4 = {} }, "directory scan"
				end
			end
		end

		-- 4. Fallback defaults for an empty / brand-new directory
		local projName = sanitizeIdentifier(path.getname(workDir))
		local hasSrcDir = os.isdir(path.join(workDir, "src"))
		local hasIncDir = os.isdir(path.join(workDir, "include"))
		local hasBuildDir = os.isdir(path.join(workDir, "build"))

		return {
			step1 = {
				workspace = {
					name     = projName,
					buildDir = hasBuildDir and "build" or "",
					modes    = { "Debug", "Release" },
					archs    = { "x86_64" },
				},
				targets = {
					{
						name       = projName,
						rawType    = "exe",
						kind       = "ConsoleApp",
						langKey    = "c++20",
						language   = "C++",
						cppdialect = "C++20",
						sources    = hasSrcDir and { "src/*.cpp" } or {},
						includes   = hasIncDir and { "include" } or {},
					},
				},
			},
			step2 = {},
			step3 = {},
			step4 = {},
		}, "defaults"
	end


---
-- Render a clean, comment-aligned `blmake.lua` from canonical `state` (`{ step1..step4 }`)
-- in any requested tier (`tiny`, `simple`, `build`, `test`, `full`).
---
	function schema.renderFromState(state, tier, opts)
		opts = opts or {}
		tier = (tier or "full"):lower()
		local workDir = opts.workDir
		local s1 = state.step1
		local s2 = state.step2 or {}
		local s3 = state.step3 or {}
		local s4 = state.step4 or {}
		local wks = s1.workspace
		local comp = s3.compiler or {}

		local commentPrefix = "--"
		local blockOpen = "--" .. "[["
		local blockClose = "]]"

		-- Multi-target projects render `Build = { name = ..., targets = { ... } }`
		if #s1.targets > 1 then
			local firstLang = s1.targets[1].langKey or "c++20"
			local isCpp = (s1.targets[1].language ~= "C")
			local defaultCompiler = os.ishost("macosx")
				and (isCpp and "clang++" or "clang")
				or (isCpp and "g++" or "gcc")
			if comp.toolset == "clang" then defaultCompiler = isCpp and "clang++" or "clang"
			elseif comp.toolset == "gcc" then defaultCompiler = isCpp and "g++" or "gcc"
			end

			local lines = {
				commentPrefix .. " Multi-target config generated by blmake!",
				commentPrefix .. " Run `blmake build` to compile, or `blmake cmake` / `blmake ninja` / `blmake gmake` to export build files.",
				"",
				"Build = {",
				string.format("    name = %s, %s workspace name", quoteLua(wks.name), commentPrefix),
				string.format("    compiler = %s, %s default compiler", quoteLua(defaultCompiler), commentPrefix),
				string.format("    std = %s, %s default language standard", quoteLua(firstLang), commentPrefix),
				string.format("    out_dir = %s, %s build output directory", quoteLua(wks.buildDir or "build"), commentPrefix),
				string.format("    warnings = {\"all\", \"extra\"}, %s compiler warnings (-W)", commentPrefix),
			}
			if comp.warningsAsErrors then
				table.insert(lines, string.format("    warnings_as_errors = true, %s treat warnings as errors", commentPrefix))
			end
			if comp.ltoInRelease then
				table.insert(lines, string.format("    lto = true, %s link-time optimization", commentPrefix))
			end
			if comp.debugSanitizers and #comp.debugSanitizers > 0 then
				table.insert(lines, string.format("    sanitizers = %s, %s debug sanitizers", formatLuaList(comp.debugSanitizers), commentPrefix))
			end
			table.insert(lines, "")
			table.insert(lines, "    targets = {")

			for _, t in ipairs(s1.targets) do
				local tdeps = (s2.deps and s2.deps[t.name]) or {}
				local texps = (s2.exports and s2.exports[t.name]) or {}
				local tovr  = (s3.targetOverrides and s3.targetOverrides[t.name]) or {}
				local thooks = (s4.hooks and s4.hooks[t.name]) or {}
				local cleanSrcs = (t.kind == "None") and (t.sources or {}) or stripHeaderOnlyGlobs(t.sources or {})

				table.insert(lines, "        {")
				table.insert(lines, string.format("            name = %s,", quoteLua(t.name)))
				table.insert(lines, string.format("            type = %s,", quoteLua(t.rawType or "exe")))
				if t.langKey and t.langKey ~= firstLang then
					table.insert(lines, string.format("            std = %s,", quoteLua(t.langKey)))
				end
				table.insert(lines, string.format("            files = %s,", formatLuaList(cleanSrcs)))
				if t.includes and #t.includes > 0 then
					table.insert(lines, string.format("            include_dirs = %s,", formatLuaList(t.includes)))
				end
				if texps.publicIncludes and #texps.publicIncludes > 0 then
					table.insert(lines, string.format("            public_includes = %s,", formatLuaList(texps.publicIncludes)))
				end
				if texps.publicDefines and #texps.publicDefines > 0 then
					table.insert(lines, string.format("            public_defines = %s,", formatLuaList(texps.publicDefines)))
				end
				if tovr.defines and #tovr.defines > 0 then
					table.insert(lines, string.format("            defines = %s,", formatLuaList(tovr.defines)))
				end
				if tdeps.libDirs and #tdeps.libDirs > 0 then
					table.insert(lines, string.format("            lib_dirs = %s,", formatLuaList(tdeps.libDirs)))
				end
				if tdeps.links and #tdeps.links > 0 then
					table.insert(lines, string.format("            libs = %s,", formatLuaList(tdeps.links)))
				end
				if tovr.excludeSources and #tovr.excludeSources > 0 then
					table.insert(lines, string.format("            exclude = %s,", formatLuaList(tovr.excludeSources)))
				end
				if tovr.compilerFlags and #tovr.compilerFlags > 0 then
					table.insert(lines, string.format("            flags = %s,", formatLuaList(tovr.compilerFlags)))
				end
				if tovr.linkerFlags and #tovr.linkerFlags > 0 then
					table.insert(lines, string.format("            linker_flags = %s,", formatLuaList(tovr.linkerFlags)))
				end
				if (thooks.preBuild and #thooks.preBuild > 0) or (thooks.postBuild and #thooks.postBuild > 0) then
					table.insert(lines, "            hooks = {")
					if thooks.preBuild and #thooks.preBuild > 0 then
						table.insert(lines, string.format("                pre_build = %s,", formatLuaList(thooks.preBuild)))
					end
					if thooks.postBuild and #thooks.postBuild > 0 then
						table.insert(lines, string.format("                post_build = %s,", formatLuaList(thooks.postBuild)))
					end
					table.insert(lines, "            },")
				end
				table.insert(lines, "        },")
			end

			table.insert(lines, "    },")
			table.insert(lines, "}")
			return schema.alignComments(table.concat(lines, "\n"))
		end

		-- Single-target `Build = { ... }` rendering across `tiny`, `simple`, `build`, `test`, `full`
		local t = s1.targets[1]
		local tdeps  = (s2.deps and s2.deps[t.name]) or {}
		local tovr   = (s3.targetOverrides and s3.targetOverrides[t.name]) or {}
		local thooks = (s4.hooks and s4.hooks[t.name]) or {}

		local isCpp = (t.language ~= "C")
		local compiler = os.ishost("macosx")
			and (isCpp and "clang++" or "clang")
			or (isCpp and "g++" or "gcc")
		if comp.toolset == "clang" then compiler = isCpp and "clang++" or "clang"
		elseif comp.toolset == "gcc" then compiler = isCpp and "g++" or "gcc"
		end

		local stdVer = t.langKey or (isCpp and "c++20" or "c17")
		local cleanSrcs = stripHeaderOnlyGlobs(t.sources or {})
		local srcDir, relFiles = splitCommonSrcDir(cleanSrcs, workDir)

		-- If <= 5 concrete source files exist in `srcDir` (or root) and globs came from default scan, list concrete filenames when simple
		if workDir and #relFiles == 1 and (relFiles[1] == "*.cpp" or relFiles[1] == "*.c") then
			local checkDir = (srcDir ~= "") and path.join(workDir, srcDir) or workDir
			local matches = os.matchfiles(path.join(checkDir, relFiles[1]))
			if #matches >= 1 and #matches <= 5 then
				table.sort(matches)
				local names = {}
				for _, m in ipairs(matches) do
					table.insert(names, path.getname(m))
				end
				relFiles = names
			end
		end

		local incDirs = {}
		for _, inc in ipairs(t.includes or {}) do
			if inc ~= srcDir then
				appendUnique(incDirs, inc)
			end
		end

		local libs = {}
		appendList(libs, tdeps.links)
		if os.ishost("linux") then appendList(libs, tdeps.linuxLinks)
		elseif os.ishost("macosx") then appendList(libs, tdeps.macosLinks)
		elseif os.ishost("windows") then appendList(libs, tdeps.windowsLinks)
		end

		local libDirs = tdeps.libDirs or {}
		local defines = tovr.defines or {}
		local exclude = tovr.excludeSources or {}
		local flags   = tovr.compilerFlags or {}
		local lflags  = tovr.linkerFlags or {}
		local outDir  = (wks.buildDir and wks.buildDir ~= "build") and wks.buildDir
			or ((workDir and os.isdir(path.join(workDir, "build"))) and "build" or "")
		local outName = t.targetName or t.name or wks.name or "app"

		local hooksStr = "{}"
		if (thooks.preBuild and #thooks.preBuild > 0) or (thooks.postBuild and #thooks.postBuild > 0) then
			local hparts = {}
			if thooks.preBuild and #thooks.preBuild > 0 then
				local val = (#thooks.preBuild == 1) and quoteLua(thooks.preBuild[1]) or formatLuaList(thooks.preBuild)
				table.insert(hparts, "pre_build = " .. val)
			end
			if thooks.postBuild and #thooks.postBuild > 0 then
				local val = (#thooks.postBuild == 1) and quoteLua(thooks.postBuild[1]) or formatLuaList(thooks.postBuild)
				table.insert(hparts, "post_build = " .. val)
			end
			hooksStr = "{" .. table.concat(hparts, ", ") .. "}"
		end

		local lines = {}

		if tier == "tiny" then
			table.insert(lines, commentPrefix .. " Minimal config generated by blmake!")
			table.insert(lines, commentPrefix .. " Add any extra Build fields as your project grows.")
			table.insert(lines, "")
			table.insert(lines, "Build = {")
			table.insert(lines, string.format("    compiler = %s, %s e.g., \"g++\", \"clang++\", \"gcc\"", quoteLua(compiler), commentPrefix))
			if srcDir ~= "" then
				table.insert(lines, string.format("    src_dir = %s, %s source directory", quoteLua(srcDir), commentPrefix))
			end
			table.insert(lines, string.format("    files = %s, %s e.g., {\"main.cpp\"} or {\"*.cpp\"}", formatLuaList(relFiles), commentPrefix))
			if #incDirs > 0 then
				table.insert(lines, string.format("    include_dirs = %s, %s include paths (-I)", formatLuaList(incDirs), commentPrefix))
			end
			if #libs > 0 then
				table.insert(lines, string.format("    libs = %s, %s linked libraries (-l)", formatLuaList(libs), commentPrefix))
			end
			table.insert(lines, string.format("    output = %s, %s output binary name", quoteLua(outName), commentPrefix))
			table.insert(lines, "}")
			return schema.alignComments(table.concat(lines, "\n"))
		end

		if tier == "simple" then
			table.insert(lines, commentPrefix .. " Simple config generated by blmake!")
			table.insert(lines, commentPrefix .. " Any field can be omitted or left empty if unused.")
			table.insert(lines, "")
			table.insert(lines, "Build = {")
			table.insert(lines, string.format("    compiler = %s, %s e.g., \"g++\", \"clang++\", \"gcc\"", quoteLua(compiler), commentPrefix))
			table.insert(lines, string.format("    std = %s, %s language standard, e.g., \"c++20\", \"c17\"", quoteLua(stdVer), commentPrefix))
			if srcDir ~= "" then
				table.insert(lines, string.format("    src_dir = %s, %s source directory", quoteLua(srcDir), commentPrefix))
			end
			if t.rawType and t.rawType ~= "exe" then
				table.insert(lines, string.format("    type = %s, %s \"exe\", \"static_lib\", \"shared_lib\", \"header_only\"", quoteLua(t.rawType), commentPrefix))
			end
			table.insert(lines, string.format("    files = %s, %s source files or globs, e.g., {\"*.cpp\"}", formatLuaList(relFiles), commentPrefix))
			table.insert(lines, string.format("    include_dirs = %s, %s include paths (-I)", formatLuaList(incDirs), commentPrefix))
			table.insert(lines, string.format("    lib_dirs = %s, %s library search paths (-L)", formatLuaList(libDirs), commentPrefix))
			table.insert(lines, string.format("    libs = %s, %s libraries to link (-l), e.g., {\"m\", \"pthread\"}", formatLuaList(libs), commentPrefix))
			table.insert(lines, string.format("    warnings = {\"all\", \"extra\"}, %s compiler warnings (-W)", commentPrefix))
			table.insert(lines, string.format("    debugging = false, %s true adds \"-g\"", commentPrefix))
			table.insert(lines, string.format("    output = %s, %s output binary name", quoteLua(outName), commentPrefix))
			table.insert(lines, string.format("    hooks = %s, %s e.g., {pre_build = \"scripts/pre_build.sh\"}", hooksStr, commentPrefix))
			table.insert(lines, "}")
			return schema.alignComments(table.concat(lines, "\n"))
		end

		if tier == "build" then
			table.insert(lines, commentPrefix .. " Standard config generated by blmake!")
			table.insert(lines, commentPrefix .. " Any field can be omitted or left empty if unused.")
			table.insert(lines, "")
			table.insert(lines, "Build = {")
			table.insert(lines, string.format("    compiler = %s, %s e.g., \"g++\", \"clang++\"", quoteLua(compiler), commentPrefix))
			table.insert(lines, string.format("    std = %s, %s language standard, e.g., \"c++20\", \"c17\"", quoteLua(stdVer), commentPrefix))
			if t.rawType and t.rawType ~= "exe" then
				table.insert(lines, string.format("    type = %s, %s \"exe\", \"static_lib\", \"shared_lib\", \"header_only\"", quoteLua(t.rawType), commentPrefix))
			end
			table.insert(lines, string.format("    src_dir = %s, %s source directory, e.g., \"src\"", quoteLua(srcDir), commentPrefix))
			table.insert(lines, string.format("    out_dir = %s, %s output directory, e.g., \"build\"", quoteLua(outDir), commentPrefix))
			table.insert(lines, string.format("    files = %s, %s source files or globs, e.g., {\"*.cpp\"}", formatLuaList(relFiles), commentPrefix))
			table.insert(lines, string.format("    exclude = %s, %s files to exclude from globs, e.g., {\"test.cpp\"}", formatLuaList(exclude), commentPrefix))
			table.insert(lines, string.format("    include_dirs = %s, %s include paths (-I)", formatLuaList(incDirs), commentPrefix))
			table.insert(lines, string.format("    defines = %s, %s preprocessor macros (-D), e.g., {\"DEBUG\"}", formatLuaList(defines), commentPrefix))
			table.insert(lines, string.format("    lib_dirs = %s, %s library search paths (-L)", formatLuaList(libDirs), commentPrefix))
			table.insert(lines, string.format("    libs = %s, %s libraries to link (-l), e.g., {\"m\", \"pthread\"}", formatLuaList(libs), commentPrefix))
			table.insert(lines, string.format("    warnings = {\"all\", \"extra\"}, %s compiler warnings (-W)", commentPrefix))
			table.insert(lines, string.format("    flags = %s, %s extra compiler flags, e.g., {\"-fno-exceptions\"}", formatLuaList(flags), commentPrefix))
			table.insert(lines, string.format("    optimization = \"\", %s optimization level, e.g., \"-O2\", \"-Os\"", commentPrefix))
			table.insert(lines, string.format("    debugging = false, %s true adds \"-g\"", commentPrefix))
			table.insert(lines, string.format("    build_type = \"\", %s \"Debug\" or \"Release\"", commentPrefix))
			table.insert(lines, string.format("    output = %s, %s output binary name", quoteLua(outName), commentPrefix))
			table.insert(lines, string.format("    hooks = %s, %s e.g., {pre_build = \"scripts/pre_build.sh\"}", hooksStr, commentPrefix))
			table.insert(lines, "}")
			table.insert(lines, "")
			table.insert(lines, commentPrefix .. " Customize behavior below!")
			table.insert(lines, blockOpen)
			table.insert(lines, "if Build.build_type == \"Debug\" then")
			table.insert(lines, "    Build.optimization = \"-O0\"")
			table.insert(lines, "    Build.debugging = true")
			table.insert(lines, "end")
			table.insert(lines, blockClose)
			return schema.alignComments(table.concat(lines, "\n"))
		end

		if tier == "test" then
			local testDefs = (#defines > 0) and defines or { "DEBUG" }
			table.insert(lines, commentPrefix .. " Test/debug config generated by blmake!")
			table.insert(lines, commentPrefix .. " Any field can be omitted or left empty if unused.")
			table.insert(lines, "")
			table.insert(lines, "Build = {")
			table.insert(lines, string.format("    compiler = %s, %s e.g., \"g++\", \"clang++\"", quoteLua(compiler), commentPrefix))
			table.insert(lines, string.format("    std = %s, %s language standard, e.g., \"c++20\"", quoteLua(stdVer), commentPrefix))
			table.insert(lines, string.format("    src_dir = %s, %s source directory, e.g., \"src\"", quoteLua(srcDir), commentPrefix))
			table.insert(lines, string.format("    out_dir = %s, %s output directory, e.g., \"build\"", quoteLua(outDir), commentPrefix))
			table.insert(lines, string.format("    files = %s, %s source files or globs, e.g., {\"*.cpp\"}", formatLuaList(relFiles), commentPrefix))
			table.insert(lines, string.format("    exclude = %s, %s files to exclude, e.g., {\"main.cpp\"}", formatLuaList(exclude), commentPrefix))
			table.insert(lines, string.format("    include_dirs = %s, %s include paths (-I)", formatLuaList(incDirs), commentPrefix))
			table.insert(lines, string.format("    defines = %s, %s preprocessor macros (-D)", formatLuaList(testDefs), commentPrefix))
			table.insert(lines, string.format("    lib_dirs = %s, %s library search paths (-L)", formatLuaList(libDirs), commentPrefix))
			table.insert(lines, string.format("    libs = %s, %s libraries to link (-l), e.g., {\"m\", \"pthread\"}", formatLuaList(libs), commentPrefix))
			table.insert(lines, string.format("    warnings = {\"all\", \"extra\"}, %s compiler warnings (-W)", commentPrefix))
			table.insert(lines, string.format("    flags = %s, %s extra compiler flags, e.g., {\"-fsanitize=address\"}", formatLuaList(flags), commentPrefix))
			table.insert(lines, string.format("    profiling = \"\", %s profiling options, e.g., \"-pg\"", commentPrefix))
			table.insert(lines, string.format("    optimization = \"-O0\", %s optimization level", commentPrefix))
			table.insert(lines, string.format("    debugging = true, %s true adds \"-g\"", commentPrefix))
			table.insert(lines, string.format("    output = \"test_runner\", %s output binary name", commentPrefix))
			table.insert(lines, string.format("    hooks = %s, %s e.g., {post_build = \"scripts/run_tests.sh\"}", hooksStr, commentPrefix))
			table.insert(lines, "}")
			return schema.alignComments(table.concat(lines, "\n"))
		end

		-- Default: "full"
		table.insert(lines, commentPrefix .. " Full config generated by blmake!")
		table.insert(lines, commentPrefix .. " Any field can be omitted or left empty if unused.")
		table.insert(lines, "")
		table.insert(lines, "Build = {")
		table.insert(lines, string.format("    compiler = %s, %s e.g., \"g++\", \"clang++\", \"gcc\", \"clang\"", quoteLua(compiler), commentPrefix))
		table.insert(lines, string.format("    std = %s, %s language standard, e.g., \"c++20\", \"c17\"", quoteLua(stdVer), commentPrefix))
		if t.rawType and t.rawType ~= "exe" then
			table.insert(lines, string.format("    type = %s, %s \"exe\", \"static_lib\", \"shared_lib\", \"header_only\"", quoteLua(t.rawType), commentPrefix))
		end
		table.insert(lines, string.format("    src_dir = %s, %s source directory, e.g., \"src\"", quoteLua(srcDir), commentPrefix))
		table.insert(lines, string.format("    out_dir = %s, %s output directory, e.g., \"build\"", quoteLua(outDir), commentPrefix))
		table.insert(lines, string.format("    output = %s, %s output binary name", quoteLua(outName), commentPrefix))
		table.insert(lines, "")
		table.insert(lines, string.format("    files = %s, %s source files or globs, e.g., {\"*.cpp\"}", formatLuaList(relFiles), commentPrefix))
		table.insert(lines, string.format("    exclude = %s, %s files to exclude from globs, e.g., {\"test.cpp\"}", formatLuaList(exclude), commentPrefix))
		table.insert(lines, string.format("    include_dirs = %s, %s include paths (-I)", formatLuaList(incDirs), commentPrefix))
		table.insert(lines, string.format("    defines = %s, %s preprocessor defines (-D), e.g., {\"DEBUG\"}", formatLuaList(defines), commentPrefix))
		table.insert(lines, "")
		table.insert(lines, string.format("    lib_dirs = %s, %s library search paths (-L)", formatLuaList(libDirs), commentPrefix))
		table.insert(lines, string.format("    libs = %s, %s libraries to link (-l), e.g., {\"m\", \"pthread\"}", formatLuaList(libs), commentPrefix))
		table.insert(lines, string.format("    linker_flags = %s, %s raw linker flags, e.g., {\"-Wl,-rpath,.\"}", formatLuaList(lflags), commentPrefix))
		table.insert(lines, string.format("    framework_paths = {}, %s macOS framework search paths (-F)", commentPrefix))
		table.insert(lines, string.format("    frameworks = {}, %s macOS frameworks (-framework)", commentPrefix))
		table.insert(lines, "")
		table.insert(lines, string.format("    warnings = {\"all\", \"extra\"}, %s compiler warnings (-W)", commentPrefix))
		table.insert(lines, string.format("    flags = %s, %s extra compiler flags, e.g., {\"-fno-exceptions\"}", formatLuaList(flags), commentPrefix))
		table.insert(lines, string.format("    optimization = \"\", %s optimization level, e.g., \"-O2\", \"-Os\"", commentPrefix))
		table.insert(lines, string.format("    debugging = false, %s true adds \"-g\"", commentPrefix))
		table.insert(lines, string.format("    lto = %s, %s true (or \"-flto\") enables link-time optimization", comp.ltoInRelease and "true" or "false", commentPrefix))
		table.insert(lines, string.format("    profiling = \"\", %s profiling options, e.g., \"-pg\"", commentPrefix))
		table.insert(lines, string.format("    build_type = \"\", %s \"Debug\" or \"Release\"", commentPrefix))
		table.insert(lines, "")
		table.insert(lines, string.format("    env_vars = {}, %s environment variables, e.g., {CC = \"gcc\", CXX = \"g++\"}", commentPrefix))
		table.insert(lines, string.format("    hooks = %s, %s e.g., {pre_build = \"scripts/pre.sh\", post_build = \"scripts/post.sh\"}", hooksStr, commentPrefix))
		table.insert(lines, string.format("    project_metadata = { %s optional metadata used by CMake/Premake generators", commentPrefix))
		table.insert(lines, string.format("        name = %s,", quoteLua(wks.name or outName)))
		table.insert(lines, "        version = \"0.1.0\",")
		table.insert(lines, "        author = \"\",")
		table.insert(lines, "    },")
		table.insert(lines, "}")
		table.insert(lines, "")
		table.insert(lines, commentPrefix .. " Customize behavior below!")
		table.insert(lines, blockOpen)
		table.insert(lines, "if Build.build_type == \"Debug\" then")
		table.insert(lines, "    Build.optimization = \"-O0\"")
		table.insert(lines, "    Build.debugging = true")
		table.insert(lines, "end")
		table.insert(lines, blockClose)
		return schema.alignComments(table.concat(lines, "\n"))
	end
