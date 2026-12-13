--
-- actions/init/_init.lua
-- Interactive `git commit`-style TOML configuration wizard & human-readable
-- `edit` mode. Saves `cmake-bns.toml` as the primary project configuration and
-- populates Premake's build-file backends directly from `cmake-bns.toml`.
--

	local p = premake
	p.init = p.init or {}
	local init = p.init


	newoption {
		trigger     = "editor",
		value       = "CMD",
		description = "Text editor command for `cmake-bns init` / `edit` (defaults to $VISUAL / $EDITOR)"
	}

	newoption {
		trigger     = "backend",
		value       = "ACTION",
		description = "Build or generate with ACTION (e.g. ninja, gmake, cmake, vs2022, xcode4, direct)"
	}

	newoption {
		trigger     = "force",
		description = "Overwrite existing cmake-bns.toml / cmake-bns.lua without prompting"
	}

	newoption {
		trigger     = "init",
		description = "Launch interactive configuration wizard before running action if cmake-bns.toml is missing"
	}

	newoption {
		trigger     = "edit",
		description = "Interactively update an existing cmake-bns.toml via human-readable prompts"
	}

	newoption {
		trigger     = "open-editor",
		description = "Open cmake-bns.toml directly in $EDITOR during `cmake-bns edit`"
	}

	newoption {
		trigger     = "emit-lua",
		description = "Also write a generated cmake-bns.lua script alongside cmake-bns.toml"
	}

	newoption {
		trigger     = "blank",
		description = "Skip interactive setup and generate a blank cmake-bns.toml with all placeholder fields"
	}

	newoption {
		trigger     = "from",
		value       = "FILE",
		description = "Export a standalone cmake-bns.lua script from a TOML config file (e.g. cmake-bns.toml)"
	}

	newoption {
		trigger     = "import",
		description = "Scan existing CMake/Makefile structure and write a pre-populated cmake-bns.toml without prompts"
	}

	newoption {
		trigger     = "auto",
		description = "Scan existing CMake/Makefile (or directory) and generate cmake-bns.toml non-interactively"
	}

	newoption {
		trigger     = "mode",
		value       = "MODE",
		description = "Build configuration mode for `cmake-bns build` / `run` (e.g. debug, release)"
	}

	newoption {
		trigger     = "target",
		value       = "NAME",
		description = "Specific target name to build or run during `cmake-bns build` / `run`"
	}


	local BACKEND_ALIASES = {
		["make"]             = "gmake",
		["gnu"]              = "gmake",
		["makefile"]         = "gmake",
		["makefiles"]        = "gmake",
		["cmakelists"]       = "cmake",
		["xcode"]            = "xcode4",
		["mac"]              = "xcode4",
		["macos"]            = "xcode4",
		["vs"]               = "vs2022",
		["msvc"]             = "vs2022",
		["visualstudio"]     = "vs2022",
		["cc"]               = "compilecommands",
		["compdb"]           = "compilecommands",
		["clangd"]           = "compilecommands",
		["compile_commands"] = "compilecommands",
		["compile-commands"] = "compilecommands",
	}


	local function searchHostTool(candidates, pathEnv)
		pathEnv = pathEnv or os.getenv("PATH") or ""
		local isWin = os.ishost("windows")
		for _, bin in ipairs(candidates) do
			if isWin and not bin:lower():endswith(".exe") then
				if os.pathsearch(bin .. ".exe", pathEnv) then
					return bin
				end
			end
			if os.pathsearch(bin, pathEnv) then
				return bin
			end
		end
		return nil
	end


	local function resolveMakeBinary(pathEnv)
		return searchHostTool({ "make", "gmake", "mingw32-make" }, pathEnv)
	end

	local function resolveNinjaBinary(pathEnv)
		return searchHostTool({ "ninja", "ninja-build" }, pathEnv)
	end

	local function resolveCmakeBinary(pathEnv)
		return searchHostTool({ "cmake" }, pathEnv)
	end

	local function resolveMsbuildBinary(pathEnv)
		return searchHostTool({ "msbuild" }, pathEnv)
	end

	local function resolveXcodebuildBinary(pathEnv)
		return searchHostTool({ "xcodebuild" }, pathEnv)
	end

	local function resolveCodeliteBinary(pathEnv)
		return searchHostTool({ "codelite-make" }, pathEnv)
	end


---
-- Detect the best native build-file backend available on the current host.
---
	function init.detectDefaultBackend()
		local pathEnv = os.getenv("PATH") or ""
		if os.ishost("windows") then
			if os.getenv("VSINSTALLDIR") or os.pathsearch("cl.exe", pathEnv) or os.pathsearch("msbuild.exe", pathEnv) then
				return "vs2022"
			elseif os.pathsearch("ninja.exe", pathEnv) then
				return "ninja"
			elseif os.pathsearch("mingw32-make.exe", pathEnv) or os.pathsearch("make.exe", pathEnv) then
				return "gmake"
			end
			return "vs2022"
		end

		if os.pathsearch("make", pathEnv) or os.pathsearch("gmake", pathEnv) then
			return "gmake"
		elseif os.pathsearch("ninja", pathEnv) then
			return "ninja"
		elseif os.ishost("macosx") then
			return "xcode4"
		end
		return "gmake"
	end


---
-- Auto-select `clang` when the POSIX default (`gcc`) is not installed on `$PATH`
-- and the active action uses a POSIX C/C++ compiler (`gmake`, `ninja`, `compilecommands`).
---
	function init.autoConfigureHostToolset(forAction)
		local actName = forAction or _ACTION or ""
		if actName ~= "gmake" and actName ~= "gmakelegacy" and actName ~= "ninja" and actName ~= "compilecommands" then
			return
		end
		if _OPTIONS["cc"] and _OPTIONS["cc"] ~= "" then
			return
		end
		if os.ishost("windows") or os.ishost("macosx") or os.ishost("emscripten") then
			return
		end
		local pathEnv = os.getenv("PATH") or ""
		if not os.pathsearch("gcc", pathEnv) and os.pathsearch("clang", pathEnv) then
			_OPTIONS["cc"] = "clang"
		end
	end


---
-- Normalize friendly backend names ("make" -> "gmake", "y"/"auto" -> host default, etc.).
---
	function init.resolveBackendName(raw)
		if not raw then return nil end
		local cleaned = tostring(raw):match("^%s*(.-)%s*$")
		if cleaned == "" then return nil end
		local low = cleaned:lower()
		if low == "n" or low == "no" or low == "skip" or low == "none" then
			return nil
		end
		if low == "y" or low == "yes" or low == "default" or low == "auto" or low == "1" then
			return init.detectDefaultBackend()
		end
		if BACKEND_ALIASES[low] then
			return BACKEND_ALIASES[low]
		end
		return low
	end


---
-- Check whether stdin and stdout are attached to an interactive terminal.
---
	function init.isInteractiveTerminal()
		if os.getenv("CMAKE_BNS_FORCE_INTERACTIVE") == "1" or os.getenv("PREMAKE_FORCE_INTERACTIVE") == "1" then
			return true
		end
		if os.ishost("windows") then
			return true
		end
		local ok = os.execute("test -t 0 -a -t 1 >/dev/null 2>&1")
		return (ok == true or ok == 0)
	end


---
-- Resolve the editor command to launch for `.toml` skeletons.
---
	function init.resolveEditor(override)
		local cmd = override
			or _OPTIONS["editor"]
			or os.getenv("CMAKE_BNS_EDITOR")
			or os.getenv("PREMAKE_EDITOR")
			or os.getenv("VISUAL")
			or os.getenv("EDITOR")

		if cmd and cmd ~= "" then
			return cmd, true
		end

		if os.ishost("windows") then
			local pathEnv = os.getenv("PATH") or ""
			if os.pathsearch("notepad.exe", pathEnv) or os.isfile("C:/Windows/System32/notepad.exe") then
				return "notepad", true
			end
			return nil, false
		end

		local candidates = { "nano", "vim", "nvim", "vi" }
		local pathEnv = os.getenv("PATH") or ""
		for _, bin in ipairs(candidates) do
			if os.pathsearch(bin, pathEnv) then
				return bin, true
			end
		end

		return nil, false
	end


	local function promptLine(question, reader)
		io.write(question)
		io.flush()
		if reader then
			return reader()
		end
		return io.read("*l")
	end


	local function promptYesNo(question, defaultYes, reader)
		local suffix = defaultYes and " [Y/n]: " or " [y/N]: "
		local answer = promptLine(question .. suffix, reader)
		if answer == nil then
			return false
		end
		answer = answer:match("^%s*(.-)%s*$"):lower()
		if answer == "" then
			return defaultYes and true or false
		end
		return (answer == "y" or answer == "yes")
	end


	local function prependErrorBanner(content, errors)
		-- Strip any previous error banner block before prepending the latest one
		content = content:gsub("^# !%+%-+%+\n(.-)# !%+%-+%+\n\n?", "")
		local header = {
			"# !+-------------------------------------------------------------------------+",
			"# | PLEASE FIX THE FOLLOWING ISSUE(S) AND SAVE AGAIN (OR EMPTY FILE TO ABORT):",
		}
		for _, err in ipairs(errors) do
			table.insert(header, "# |   - " .. err)
		end
		table.insert(header, "# !+-------------------------------------------------------------------------+")
		table.insert(header, "")
		return table.concat(header, "\n") .. content
	end


	local function launchEditor(editorCmd, filePath, runner)
		local quotedPath = '"' .. filePath:gsub('"', '\\"') .. '"'
		local fullCmd = editorCmd .. " " .. quotedPath
		if runner then
			return runner(fullCmd, filePath)
		end
		local ok = os.execute(fullCmd)
		return (ok == true or ok == 0)
	end


---
-- Open a single TOML skeleton step in the user's editor, parse, and validate.
-- If validation fails, offers to re-open the buffer with inline `#` error
-- comments so the user never loses their edits.
---
	function init.editAndValidateStep(stepLabel, filenameHint, initialContent, validatorFn, opts)
		opts = opts or {}
		local editorCmd, editorFound = init.resolveEditor(opts.editor)
		if not editorFound and not opts.editorRunner then
			return nil, "NO_EDITOR_AVAILABLE"
		end
		editorCmd = editorCmd or "vi"
		local workDir = opts.workDir or os.getcwd()
		local tmpPath = path.join(workDir, filenameHint)
		local buffer = initialContent

		local function cleanup()
			if os.isfile(tmpPath) then
				os.remove(tmpPath)
			end
		end

		while true do
			local okWrite, writeErr = io.writefile(tmpPath, buffer)
			if not okWrite then
				cleanup()
				return nil, "Failed to write temporary config '" .. tmpPath .. "': " .. tostring(writeErr)
			end

			printf("Opening %s in '%s'...", stepLabel, editorCmd)
			local exitedCleanly = launchEditor(editorCmd, tmpPath, opts.editorRunner)
			if not exitedCleanly then
				cleanup()
				if not opts.editorRunner then
					return nil, "EDITOR_LAUNCH_FAILED"
				end
				return nil, "Aborted (editor exited with non-zero status)."
			end

			local edited = io.readfile(tmpPath)
			if not edited or not p.toml.hasContent(edited) then
				cleanup()
				return nil, "Aborted (configuration file was left empty)."
			end

			buffer = edited
			local parsed, parseErr = p.toml.parse(edited)
			local validationErrors = nil

			if not parsed then
				validationErrors = { "TOML syntax error - " .. tostring(parseErr) }
			else
				local validated, errs = validatorFn(parsed)
				if validated then
					cleanup()
					return validated, nil
				end
				validationErrors = errs
			end

			term.pushColor(term.errorColor)
			printf("\nValidation failed in %s:", stepLabel)
			for _, e in ipairs(validationErrors) do
				printf("  - %s", e)
			end
			term.popColor()

			if opts.nonInteractiveRetry == false then
				cleanup()
				return nil, table.concat(validationErrors, "; ")
			end

			if not promptYesNo("Re-open in editor to fix?", true, opts.promptReader) then
				cleanup()
				return nil, "Aborted by user."
			end

			buffer = prependErrorBanner(buffer, validationErrors)
		end
	end


---
-- Parse and validate a unified `cmake-bns.toml` file into wizard state.
---
	function init.loadTomlState(tomlPath)
		local absToml = path.getabsolute(tomlPath)
		if not os.isfile(absToml) then
			print(string.format("Error: TOML configuration file '%s' not found.", tomlPath))
			return nil
		end

		local raw = io.readfile(absToml)
		local parsed, parseErr = p.toml.parse(raw or "")
		if not parsed then
			term.pushColor(term.errorColor)
			printf("TOML syntax error in '%s': %s", path.getname(absToml), tostring(parseErr))
			term.popColor()
			return nil
		end

		local state, valErrors = p.init.steps.validateUnifiedToml(parsed)
		if not state then
			term.pushColor(term.errorColor)
			printf("Validation failed in '%s':", path.getname(absToml))
			for _, e in ipairs(valErrors) do
				printf("  - %s", e)
			end
			term.popColor()
			return nil
		end

		return state, absToml
	end


---
-- Populate Premake's in-memory configuration containers directly from a
-- validated wizard state without needing to write an intermediate `.lua` file.
---
	function init.applyStateToBackend(state, configPath)
		local absConfig = path.getabsolute(configPath)
		local configDir = path.getdirectory(absConfig)
		local luaSource = p.init.emit.generateLua(state)

		local chunk, loadErr = load(luaSource, "@" .. absConfig)
		if not chunk then
			p.error("Internal error compiling configuration '%s': %s", path.getname(absConfig), tostring(loadErr))
			return false
		end

		local prevScript = _SCRIPT
		local prevScriptDir = _SCRIPT_DIR
		local prevDir = os.getcwd()

		_SCRIPT = absConfig
		_SCRIPT_DIR = configDir
		os.chdir(configDir)

		local ok, runErr = pcall(chunk)

		os.chdir(prevDir)
		_SCRIPT = prevScript
		_SCRIPT_DIR = prevScriptDir

		if not ok then
			p.error("Error applying configuration '%s': %s", path.getname(absConfig), tostring(runErr))
			return false
		end
		return true
	end


---
-- Parse `cmake-bns.toml` and populate Premake's backend containers directly in memory.
---
	function init.applyTomlToBackend(tomlPath)
		local state, absToml = init.loadTomlState(tomlPath)
		if not state then
			return false
		end
		return init.applyStateToBackend(state, absToml)
	end


	local function resolveDefaultOutputPath(opts, workDir, defaultFilename)
		if opts.outputPath then
			return path.getabsolute(opts.outputPath)
		end
		if not opts.workDir and _OPTIONS["file"] and _OPTIONS["file"] ~= "" then
			return path.getabsolute(_OPTIONS["file"])
		end
		return path.join(workDir, defaultFilename)
	end


---
-- Execute a real Premake backend action (gmake, ninja, vs2022, xcode4, etc.)
-- directly against a `cmake-bns.toml` (in memory) or `cmake-bns.lua` script.
---
	function init.runBackend(actionName, scriptPath)
		actionName = init.resolveBackendName(actionName) or actionName
		local act = p.action.get(actionName)
		if not act or not p.action.isConfigurable(act) then
			return false, string.format("Unknown or non-build backend '%s'.", tostring(actionName))
		end

		init.autoConfigureHostToolset(actionName)

		local prevMainScript = _MAIN_SCRIPT
		local prevMainScriptDir = _MAIN_SCRIPT_DIR
		local prevAction = _ACTION

		local function restoreGlobals()
			if prevAction then
				p.action.set(prevAction)
			else
				_ACTION = nil
			end
			_MAIN_SCRIPT = prevMainScript
			_MAIN_SCRIPT_DIR = prevMainScriptDir
		end

		p.api.reset()

		_MAIN_SCRIPT = path.getabsolute(scriptPath)
		_MAIN_SCRIPT_DIR = path.getdirectory(_MAIN_SCRIPT)

		p.action.set(actionName)
		local currentAct = p.action.current()
		if currentAct then
			p.action.initialize(currentAct.trigger)
		end

		if path.hasextension(_MAIN_SCRIPT, ".toml") then
			if not init.applyTomlToBackend(_MAIN_SCRIPT) then
				local failName = path.getname(_MAIN_SCRIPT)
				restoreGlobals()
				return false, string.format("Failed to apply '%s'.", failName)
			end
		elseif p.blmake and p.blmake.schema and p.blmake.schema.isBlmakeScript(_MAIN_SCRIPT) then
			if not p.blmake.applyToBackend(_MAIN_SCRIPT) then
				local failName = path.getname(_MAIN_SCRIPT)
				restoreGlobals()
				return false, string.format("Failed to apply '%s'.", failName)
			end
		else
			local prevDir = os.getcwd()
			os.chdir(_MAIN_SCRIPT_DIR)
			local okRun, runErr = pcall(dofile, _MAIN_SCRIPT)
			os.chdir(prevDir)
			if not okRun then
				restoreGlobals()
				return false, tostring(runErr)
			end
		end

		p.main.preBake()
		p.main.bake()
		p.main.postBake()
		p.main.validate()
		p.main.preAction()
		p.main.callAction()
		p.main.postAction()

		restoreGlobals()
		return true
	end


---
-- Run the full interactive TOML wizard, write `cmake-bns.toml` as the primary
-- project config (plus `cmake-bns.lua` if `--emit-lua` is requested), and
-- optionally invoke the real build-file generation backend.
---
	function init.runWizard(opts)
		opts = opts or {}
		local workDir = path.getabsolute(opts.workDir or os.getcwd())
		local outFile = resolveDefaultOutputPath(opts, workDir, "cmake-bns.toml")

		if os.isfile(outFile) and not (opts.force or _OPTIONS["force"]) then
			local rel = path.getrelative(workDir, outFile)
			if not promptYesNo(string.format("'%s' already exists. Overwrite it?", rel), false, opts.promptReader) then
				print("Aborted (existing file kept).")
				return false
			end
		end

		-- Step 1: Check for existing CMake / Makefile build structure first; fallback to directory file scan
		local imported = (not opts.ignoreBuildFiles) and (opts.detectedBuild or p.init.buildscan.detect(workDir)) or nil
		local scan = nil
		if imported then
			local st = imported.summaryStats or {}
			printf(
				"Detected existing %s: %d target(s), %d linked lib(s), %d define(s), %d compiler flag(s).",
				imported.sourceLabel, st.targets or 0, st.links or 0, st.defines or 0, st.compilerFlags or 0
			)
		else
			print("Scanning working directory for C/C++ sources...")
			scan = p.init.scanner.scanDirectory(workDir)
			if scan.found then
				printf("Detected %d source file(s) and %d header file(s); pre-populating Step 1.", scan.sourceCount, scan.headerCount)
			else
				print("No C/C++ files detected; preparing Step 1 with blank defaults.")
			end
		end

		local step1Toml = p.init.steps.renderStep1(scan, imported)
		local step1, err1 = init.editAndValidateStep(
			"Step 1 (Workspace & Targets)",
			".cmake-bns-init-step1.toml",
			step1Toml,
			p.init.steps.validateStep1,
			opts
		)
		if not step1 then
			if (err1 == "NO_EDITOR_AVAILABLE" or err1 == "EDITOR_LAUNCH_FAILED") and p.init.edit then
				print("Text editor unavailable; switching seamlessly to interactive prompt mode (`cmake-bns edit`)...")
				return p.init.edit.runEdit({
					workDir           = workDir,
					configPath        = outFile,
					autoCreate        = true,
					skipBackendPrompt = opts.skipBackendPrompt,
					backend           = opts.backend,
					promptReader      = opts.promptReader,
				})
			end
			print(err1)
			return false
		end

		-- Automatically accept optional Step 2/3/4 fields discovered from existing build files (or header/lib scan)
		-- so skipping an optional editor step preserves all inferred settings!
		local fallbackState = imported or (scan and scan.inferredState) or nil
		local step2, step3, step4 = p.init.steps.reconcileImportedState(step1, fallbackState)

		-- Step 2 (Optional): Dependencies, Linking & Library Exports
		local step2Prompt = p.init.steps.hasStep2Data(step2)
			and "Dependencies were pre-populated from existing build files. Edit Step 2 in editor? (No = keep detected)"
			or "Configure dependencies, linked libraries, or public exports?"
		if promptYesNo(step2Prompt, false, opts.promptReader) then
			local step2Toml = p.init.steps.renderStep2(step1, step2)
			local edited2, err2 = init.editAndValidateStep(
				"Step 2 (Dependencies & Linking)",
				".cmake-bns-init-step2.toml",
				step2Toml,
				function(parsed) return p.init.steps.validateStep2(parsed, step1) end,
				opts
			)
			if not edited2 then
				print(err2)
				return false
			end
			step2 = edited2
		end

		-- Step 3 (Optional): Compiler Settings & OS Overrides
		local step3Prompt = p.init.steps.hasStep3Data(step3)
			and "Compiler flags/defines were pre-populated from existing build files. Edit Step 3 in editor? (No = keep detected)"
			or "Configure compiler flags, sanitizers, or OS-specific overrides?"
		if promptYesNo(step3Prompt, false, opts.promptReader) then
			local step3Toml = p.init.steps.renderStep3(step1, step3)
			local edited3, err3 = init.editAndValidateStep(
				"Step 3 (Compiler & Platform Rules)",
				".cmake-bns-init-step3.toml",
				step3Toml,
				function(parsed) return p.init.steps.validateStep3(parsed, step1) end,
				opts
			)
			if not edited3 then
				print(err3)
				return false
			end
			step3 = edited3
		end

		-- Step 4 (Optional): Pre/Post-Build Hooks & Debugger Launch Settings
		local step4Prompt = p.init.steps.hasStep4Data(step4)
			and "Build hooks/debugger settings were pre-populated. Edit Step 4 in editor? (No = keep detected)"
			or "Configure pre/post-build commands or IDE debugger settings?"
		if promptYesNo(step4Prompt, false, opts.promptReader) then
			local step4Toml = p.init.steps.renderStep4(step1, step4)
			local edited4, err4 = init.editAndValidateStep(
				"Step 4 (Build Hooks & Debugger)",
				".cmake-bns-init-step4.toml",
				step4Toml,
				function(parsed) return p.init.steps.validateStep4(parsed, step1) end,
				opts
			)
			if not edited4 then
				print(err4)
				return false
			end
			step4 = edited4
		end

		local finalState = {
			step1 = step1,
			step2 = step2,
			step3 = step3,
			step4 = step4,
		}

		local writeAsLua = path.hasextension(outFile, ".lua")
		local outContent = writeAsLua
			and p.init.emit.generateLua(finalState)
			or p.init.steps.renderUnifiedConfig(finalState, imported and imported.sourceLabel or nil)

		local okWrite, writeErr = io.writefile(outFile, outContent)
		if not okWrite then
			p.error("Failed to write '%s': %s", outFile, tostring(writeErr))
			return false
		end

		term.pushColor(term.infoColor)
		printf("Generated %s.", path.getrelative(workDir, outFile))
		term.popColor()

		if not writeAsLua and (opts.emitLua or _OPTIONS["emit-lua"]) then
			local luaPath = path.join(path.getdirectory(outFile), "cmake-bns.lua")
			io.writefile(luaPath, p.init.emit.generateLua(finalState))
			printf("Exported %s.", path.getrelative(workDir, luaPath))
		end

		if opts.skipBackendPrompt then
			return true, outFile
		end

		return init.promptOrRunBackend(outFile, opts, opts.promptReader)
	end


---
-- Prompt for (or directly execute) a build backend after saving `outFile`,
-- accepting `"y"` / `"make"` / `"vs"` / `"xcode"` aliases and re-prompting on typos.
---
	function init.promptOrRunBackend(outFile, opts, reader)
		opts = opts or {}
		local explicitBackend = opts.backend or _OPTIONS["backend"]
		if explicitBackend and explicitBackend ~= "" then
			local resolved = init.resolveBackendName(explicitBackend) or explicitBackend
			local okBackend, backendErr = init.runBackend(resolved, outFile)
			if not okBackend then
				p.error("%s", backendErr)
				return false
			end
			return true, outFile
		end

		local defaultBackend = init.detectDefaultBackend()
		while true do
			local ans = promptLine(
				string.format(
					"Generate build files now? ('y'=%s, gmake, ninja, vs2022, xcode4, compilecommands, or Enter to skip): ",
					defaultBackend
				),
				reader
			)
			local resolved = init.resolveBackendName(ans)
			if not resolved then
				print("Done. Run `cmake-bns`, `cmake-bns build`, or `cmake-bns edit` anytime.")
				return true, outFile
			end

			local act = p.action.get(resolved)
			if act and p.action.isConfigurable(act) then
				local okBackend, backendErr = init.runBackend(resolved, outFile)
				if not okBackend then
					p.error("%s", backendErr)
					return false
				end
				return true, outFile
			end

			printf("  ! Unknown backend '%s' (valid: gmake, ninja, vs2022, xcode4, compilecommands, or Enter to skip).", tostring(ans))
			if not reader and not init.isInteractiveTerminal() then
				return false
			end
		end
	end


---
-- Write a single, non-interactive blank TOML configuration file (`cmake-bns.toml`)
-- containing all required and optional placeholder fields.
---
	function init.writeBlankConfig(opts)
		opts = opts or {}
		local workDir = path.getabsolute(opts.workDir or os.getcwd())
		local outToml = resolveDefaultOutputPath(opts, workDir, "cmake-bns.toml")

		if os.isfile(outToml) and not (opts.force or _OPTIONS["force"]) then
			local rel = path.getrelative(workDir, outToml)
			if init.isInteractiveTerminal() and not opts.nonInteractive then
				if not promptYesNo(string.format("'%s' already exists. Overwrite it?", rel), false, opts.promptReader) then
					print("Aborted (existing file kept).")
					return false
				end
			else
				print(string.format("Error: '%s' already exists (use --force to overwrite).", rel))
				return false
			end
		end

		local content = p.init.steps.renderBlankConfig()
		local okWrite, writeErr = io.writefile(outToml, content)
		if not okWrite then
			p.error("Failed to write '%s': %s", outToml, tostring(writeErr))
			return false
		end

		local relOut = path.getrelative(workDir, outToml)
		term.pushColor(term.infoColor)
		printf("Generated blank configuration template '%s'.", relOut)
		term.popColor()
		printf("Fill in the [REQUIRED] fields (or run `cmake-bns edit`), then run `cmake-bns gmake`.", relOut)
		return true, outToml
	end


---
-- Parse and validate a unified TOML config file (such as `cmake-bns.toml`) and
-- export a standalone `cmake-bns.lua` script without opening an interactive editor.
---
	function init.generateFromToml(tomlPath, opts)
		opts = opts or {}
		local state, absToml
		if p.blmake and p.blmake.schema and p.blmake.schema.isBlmakeScript(tomlPath) then
			local cfgOrErr
			state, cfgOrErr = p.blmake.schema.loadState(tomlPath)
			if not state then
				io.stderr:write(tostring(cfgOrErr) .. "\n")
				return false
			end
			absToml = path.getabsolute(tomlPath)
		else
			state, absToml = init.loadTomlState(tomlPath)
			if not state then
				return false
			end
		end

		local outDir = opts.workDir and path.getabsolute(opts.workDir) or path.getdirectory(absToml)
		local outLua = opts.outputPath or path.join(outDir, "cmake-bns.lua")

		local luaContent = p.init.emit.generateLua(state)
		local okWrite, writeErr = io.writefile(outLua, luaContent)
		if not okWrite then
			p.error("Failed to write '%s': %s", outLua, tostring(writeErr))
			return false
		end

		term.pushColor(term.infoColor)
		printf("Generated %s from %s.", path.getrelative(os.getcwd(), outLua), path.getname(absToml))
		term.popColor()

		local backend = opts.backend or _OPTIONS["backend"]
		if backend and backend ~= "" and not opts.skipBackend then
			local okBackend, backendErr = init.runBackend(backend, outLua)
			if not okBackend then
				p.error("%s", backendErr)
				return false
			end
		end

		return true, outLua
	end


---
-- Scan existing CMake / Makefile (or fallback directory scan) and either write
-- a pre-populated `cmake-bns.toml` (`--import`) or emit `cmake-bns.lua` directly (`--auto`).
---
	function init.importExistingBuild(opts)
		opts = opts or {}
		local workDir = path.getabsolute(opts.workDir or os.getcwd())
		local imported = p.init.buildscan.detect(workDir)
		local state = nil
		local label = "directory scan"

		if imported then
			state = imported
			label = imported.sourceLabel
			local st = imported.summaryStats or {}
			printf(
				"Imported %s: %d target(s), %d linked lib(s), %d define(s), %d compiler flag(s).",
				label, st.targets or 0, st.links or 0, st.defines or 0, st.compilerFlags or 0
			)
		else
			local scan = p.init.scanner.scanDirectory(workDir)
			if not scan.found then
				print("Error: no existing build files or C/C++ source files found to auto-import.")
				return false
			end
			if scan.inferredState then
				state = scan.inferredState
			else
				local step1Parsed = p.toml.parse(p.init.steps.renderStep1(scan))
				local s1, errs = p.init.steps.validateStep1(step1Parsed)
				if not s1 then
					print("Error: " .. table.concat(errs or {}, "; "))
					return false
				end
				state = { step1 = s1, step2 = {}, step3 = {}, step4 = {} }
			end
		end

		local defaultOutName = (opts.emitLua and not opts.emitToml) and "cmake-bns.lua" or "cmake-bns.toml"
		local outPath = resolveDefaultOutputPath(opts, workDir, defaultOutName)

		if os.isfile(outPath) and not (opts.force or _OPTIONS["force"]) then
			print(string.format("Error: '%s' already exists (use --force to overwrite).", path.getrelative(workDir, outPath)))
			return false
		end

		local writeAsLua = path.hasextension(outPath, ".lua")
		local content = writeAsLua
			and p.init.emit.generateLua(state)
			or p.init.steps.renderUnifiedConfig(state, label)

		local okWrite, writeErr = io.writefile(outPath, content)
		if not okWrite then
			p.error("Failed to write '%s': %s", outPath, tostring(writeErr))
			return false
		end

		term.pushColor(term.infoColor)
		printf("Generated '%s' from %s.", path.getrelative(workDir, outPath), label)
		term.popColor()

		if not writeAsLua and (opts.emitLua or _OPTIONS["emit-lua"]) then
			local luaPath = path.join(path.getdirectory(outPath), "cmake-bns.lua")
			io.writefile(luaPath, p.init.emit.generateLua(state))
			printf("Exported '%s'.", path.getrelative(workDir, luaPath))
		end

		local backend = opts.backend or _OPTIONS["backend"]
		if backend and backend ~= "" and not opts.skipBackend then
			local okBackend, backendErr = init.runBackend(backend, outPath)
			if not okBackend then
				p.error("%s", backendErr)
				return false
			end
		end

		return true, outPath
	end


	newaction {
		trigger     = "init",
		shortname   = "Interactive Configuration Wizard",
		description = "Create cmake-bns.toml interactively via TOML editor steps (or non-interactively with --blank / --import / --auto / --from)",
		aliases     = { "wizard" },

		execute = function()
			local ok
			if _OPTIONS["edit"] then
				ok = p.init.edit.runEdit()
			elseif _OPTIONS["blank"] then
				ok = init.writeBlankConfig()
			elseif _OPTIONS["import"] then
				ok = init.importExistingBuild({ emitToml = true, skipBackend = true })
			elseif _OPTIONS["auto"] then
				ok = init.importExistingBuild({ emitToml = true })
			elseif _OPTIONS["from"] then
				local src = (_OPTIONS["from"] ~= "") and _OPTIONS["from"] or "cmake-bns.toml"
				ok = init.generateFromToml(src)
			else
				ok = init.runWizard()
			end

			if not ok then
				os.exit(1)
			end
		end
	}


	newaction {
		trigger     = "edit",
		shortname   = "Interactive Configuration Editor",
		description = "Update cmake-bns.toml interactively through human-readable prompts",
		aliases     = { "configure", "config" },

		execute = function()
			local ok = p.init.edit.runEdit()
			if not ok then
				os.exit(1)
			end
		end
	}


---
-- Record the last generated Premake build backend inside out-of-tree workspace
-- build directories (and touch the primary build file) so `blmake build`,
-- `blmake rebuild`, and `blmake run` automatically invoke the active build system.
---
	function init.recordGeneratedBackend(trigger)
		if not trigger or trigger == "" or trigger == "compilecommands" then
			return
		end

		local mainDir = path.normalize(path.getabsolute(_MAIN_SCRIPT_DIR or os.getcwd()))
		for wks in p.global.eachWorkspace() do
			local loc = wks.location and path.getabsolute(wks.location) or nil
			if loc and os.isdir(loc) then
				local artifact = nil
				if trigger == "ninja" then
					local bn = path.join(loc, "build.ninja")
					local wn = path.join(loc, wks.name .. ".ninja")
					artifact = os.isfile(bn) and bn or (os.isfile(wn) and wn or nil)
				elseif trigger == "gmake" or trigger == "gmakelegacy" then
					local mf = path.join(loc, "Makefile")
					local wm = path.join(loc, wks.name .. ".make")
					artifact = os.isfile(mf) and mf or (os.isfile(wm) and wm or nil)
				elseif trigger == "vs2026" then
					local sx = path.join(loc, wks.name .. ".slnx")
					artifact = os.isfile(sx) and sx or nil
				elseif trigger:sub(1, 2) == "vs" then
					local sln = path.join(loc, wks.name .. ".sln")
					artifact = os.isfile(sln) and sln or nil
				elseif trigger == "xcode4" then
					local xcws = path.join(loc, wks.name .. ".xcworkspace/contents.xcworkspacedata")
					if os.isfile(xcws) then
						artifact = xcws
					else
						local prjs = os.matchdirs(path.join(loc, "*.xcodeproj"))
						if #prjs > 0 and os.isfile(path.join(prjs[1], "project.pbxproj")) then
							artifact = path.join(prjs[1], "project.pbxproj")
						end
					end
				elseif trigger == "codelite" then
					local clw = path.join(loc, wks.name .. ".workspace")
					artifact = os.isfile(clw) and clw or nil
				end

				if artifact and os.isfile(artifact) then
					if os.touchfile then
						os.touchfile(artifact)
					end
					if path.normalize(loc) ~= mainDir then
						io.writefile(path.join(loc, ".blmake-backend"), trigger .. "\n")
					end
				end
			end
		end
	end


	local function readFileHead(fpath, maxBytes)
		maxBytes = maxBytes or 512
		if not fpath or not os.isfile(fpath) then
			return ""
		end
		local fh = io.open(fpath, "rb")
		if fh and type(fh) == "userdata" then
			local chunk = fh:read(maxBytes) or ""
			fh:close()
			return chunk
		end
		local full = io.readfile(fpath) or ""
		return full:sub(1, maxBytes)
	end


	local function statMtime(fpath)
		if not fpath then
			return 0
		end
		local st = os.stat and os.stat(fpath) or nil
		return (st and st.mtime) or 0
	end


	local function isPremakeGeneratedHeader(head)
		if not head or head == "" then
			return false
		end
		return head:find("generated by Premake", 1, true) ~= nil
			or head:find("autogenerated by Premake", 1, true) ~= nil
	end


	local function inferVsActionFromSln(slnPath)
		if slnPath:lower():endswith(".slnx") then
			return "vs2026"
		end
		local head = readFileHead(slnPath, 512)
		if head:find("Version 18", 1, true) then return "vs2026"
		elseif head:find("Version 17", 1, true) then return "vs2022"
		elseif head:find("Version 16", 1, true) then return "vs2019"
		elseif head:find("Version 15", 1, true) then return "vs2017"
		elseif head:find("Version 14", 1, true) then return "vs2015"
		end
		return "vs2022"
	end


	local function isIdeBackendRunnableOnHost(backend, pathEnv, hasCommandRunner)
		if hasCommandRunner then
			return true
		end
		if backend:sub(1, 2) == "vs" then
			return os.ishost("windows") or (resolveMsbuildBinary(pathEnv) ~= nil)
		elseif backend == "xcode4" then
			return os.ishost("macosx") or (resolveXcodebuildBinary(pathEnv) ~= nil)
		elseif backend == "codelite" then
			return resolveCodeliteBinary(pathEnv) ~= nil
		end
		return true
	end


---
-- Inspect candidate build directories (and workspace root) to detect any already-
-- generated build system (`ninja`, `gmake`, `cmake`, `vs*`, `xcode4`, `codelite`,
-- or external Ninja/Make/CMake builds) before `blmake build` / `rebuild` / `run`.
---
	function init.detectActiveBuildSystem(workDir, opts)
		opts = opts or {}
		workDir = path.getabsolute(workDir or os.getcwd())
		local normWork = path.normalize(workDir)
		local pathEnv = os.getenv("PATH") or ""
		local hasRunner = (opts.commandRunner ~= nil)

		local candDirs = {}
		local seenDirs = {}
		local function addCandDir(d)
			if not d or d == "" then
				return
			end
			local abs = path.isabsolute(d) and path.normalize(d) or path.normalize(path.join(workDir, d))
			if not seenDirs[abs] then
				seenDirs[abs] = true
				table.insert(candDirs, abs)
			end
		end

		if opts.buildDir and opts.buildDir ~= "" then
			addCandDir(opts.buildDir)
		end
		if not opts.workDir and _OPTIONS["to"] and _OPTIONS["to"] ~= "" then
			addCandDir(_OPTIONS["to"])
		end
		if opts.blCfg then
			if opts.blCfg.buildDir and opts.blCfg.buildDir ~= "" then addCandDir(opts.blCfg.buildDir) end
			if opts.blCfg.outDir and opts.blCfg.outDir ~= "" then addCandDir(opts.blCfg.outDir) end
		end
		if opts.tomlState and opts.tomlState.step1 and opts.tomlState.step1.workspace then
			addCandDir(opts.tomlState.step1.workspace.buildDir)
		end
		if opts.configPath and path.hasextension(opts.configPath, ".lua") and os.isfile(opts.configPath) then
			if not (p.blmake and p.blmake.schema and p.blmake.schema.isBlmakeScript(opts.configPath)) then
				local rawLua = io.readfile(opts.configPath) or ""
				local stripped = rawLua:gsub("%-%-%[%[.-%]%]", ""):gsub("%-%-[^\n]*", "")
				local cfgBase = path.getdirectory(path.getabsolute(opts.configPath))
				for loc in stripped:gmatch("%f[%w_]location%s*%(?%s*[\"']([^\"'%%]+)[\"']") do
					addCandDir(path.isabsolute(loc) and loc or path.join(cfgBase, loc))
				end
			end
		end

		addCandDir("build")
		addCandDir("builddir")
		addCandDir("out")
		local reqMode = tostring(opts.mode or _OPTIONS["mode"] or ""):lower()
		if reqMode == "release" then
			addCandDir("cmake-build-release")
			addCandDir("cmake-build-debug")
		else
			addCandDir("cmake-build-debug")
			addCandDir("cmake-build-release")
		end
		addCandDir(workDir)

		local candidates = {}

		for dirOrder, dir in ipairs(candDirs) do
			if os.isdir(dir) then
				local isRoot = (path.normalize(dir) == normWork)

				local ninjaFile = path.join(dir, "build.ninja")
				if not os.isfile(ninjaFile) and not isRoot then
					local nlist = os.matchfiles(path.join(dir, "*.ninja"))
					if #nlist > 0 then
						table.sort(nlist)
						ninjaFile = nlist[1]
					else
						ninjaFile = nil
					end
				elseif not os.isfile(ninjaFile) then
					ninjaFile = nil
				end
				local ninjaHead = ninjaFile and readFileHead(ninjaFile) or ""
				local ninjaIsPremake = ninjaFile ~= nil and isPremakeGeneratedHeader(ninjaHead)

				local makeFile = path.join(dir, "Makefile")
				if not os.isfile(makeFile) and not isRoot then
					local mlist = os.matchfiles(path.join(dir, "*.make"))
					if #mlist > 0 then
						table.sort(mlist)
						makeFile = mlist[1]
					else
						makeFile = nil
					end
				elseif not os.isfile(makeFile) then
					makeFile = nil
				end
				local makeHead = makeFile and readFileHead(makeFile) or ""
				local makeIsPremake = makeFile ~= nil and isPremakeGeneratedHeader(makeHead)

				local slnxFiles = not isRoot and os.matchfiles(path.join(dir, "*.slnx")) or {}
				local slnFiles  = not isRoot and os.matchfiles(path.join(dir, "*.sln")) or {}
				table.sort(slnxFiles)
				table.sort(slnFiles)
				local vsFile = slnxFiles[1] or slnFiles[1]

				local xcwsDirs  = not isRoot and os.matchdirs(path.join(dir, "*.xcworkspace")) or {}
				local xcprjDirs = not isRoot and os.matchdirs(path.join(dir, "*.xcodeproj")) or {}
				table.sort(xcwsDirs)
				table.sort(xcprjDirs)
				local xcodeArtifact = nil
				if xcwsDirs[1] and os.isfile(path.join(xcwsDirs[1], "contents.xcworkspacedata")) then
					xcodeArtifact = path.join(xcwsDirs[1], "contents.xcworkspacedata")
				elseif xcprjDirs[1] and os.isfile(path.join(xcprjDirs[1], "project.pbxproj")) then
					xcodeArtifact = path.join(xcprjDirs[1], "project.pbxproj")
				end

				local clFiles = not isRoot and os.matchfiles(path.join(dir, "*.workspace")) or {}
				table.sort(clFiles)
				local codeliteFile = nil
				for _, cf in ipairs(clFiles) do
					if readFileHead(cf, 256):find("<CodeLite_Workspace", 1, true) then
						codeliteFile = cf
						break
					end
				end

				-- Check for an active CMake build directory (`CMakeCache.txt` + non-Premake generator files)
				local cmakeCache = path.join(dir, "CMakeCache.txt")
				local hasActiveCmake = false
				local cmakeMtime = 0
				if os.isfile(cmakeCache) then
					local genArtifact = nil
					if ninjaFile and not ninjaIsPremake then
						genArtifact = ninjaFile
					elseif makeFile and not makeIsPremake then
						genArtifact = makeFile
					elseif vsFile then
						genArtifact = vsFile
					elseif xcodeArtifact then
						genArtifact = xcodeArtifact
					end
					if genArtifact then
						hasActiveCmake = true
						cmakeMtime = math.max(statMtime(cmakeCache), statMtime(genArtifact))
					end
				end

				-- Check authoritative `.blmake-backend` marker inside out-of-tree build directory
				local markerUsed = false
				if not isRoot then
					local markerPath = path.join(dir, ".blmake-backend")
					if os.isfile(markerPath) then
						local markerTrig = (io.readfile(markerPath) or ""):match("^%s*(%S+)%s*$")
						local markerMtime = statMtime(markerPath)
						if markerTrig and markerTrig ~= "" and not (hasActiveCmake and cmakeMtime > markerMtime) then
							local validArtifact = nil
							if markerTrig == "ninja" and ninjaIsPremake then
								validArtifact = ninjaFile
							elseif (markerTrig == "gmake" or markerTrig == "gmakelegacy") and makeIsPremake then
								validArtifact = makeFile
							elseif markerTrig:sub(1, 2) == "vs" and vsFile and isIdeBackendRunnableOnHost(markerTrig, pathEnv, hasRunner) then
								validArtifact = vsFile
							elseif markerTrig == "xcode4" and xcodeArtifact and isIdeBackendRunnableOnHost("xcode4", pathEnv, hasRunner) then
								validArtifact = xcodeArtifact
							elseif markerTrig == "codelite" and codeliteFile and isIdeBackendRunnableOnHost("codelite", pathEnv, hasRunner) then
								validArtifact = codeliteFile
							end

							if validArtifact then
								table.insert(candidates, {
									kind       = "premake",
									backend    = markerTrig,
									buildDir   = dir,
									artifact   = validArtifact,
									mtime      = math.max(markerMtime, statMtime(validArtifact)),
									fromMarker = true,
									isRoot     = false,
									priority   = 100,
									dirOrder   = dirOrder,
								})
								markerUsed = true
							end
						end
					end
				end

				if not markerUsed then
					if hasActiveCmake then
						table.insert(candidates, {
							kind       = "cmake",
							backend    = "cmake",
							buildDir   = dir,
							artifact   = cmakeCache,
							mtime      = cmakeMtime,
							fromMarker = false,
							isRoot     = isRoot,
							priority   = 50,
							dirOrder   = dirOrder,
						})
					end

					if ninjaFile then
						if ninjaIsPremake then
							table.insert(candidates, {
								kind       = "premake",
								backend    = "ninja",
								buildDir   = dir,
								artifact   = ninjaFile,
								mtime      = statMtime(ninjaFile),
								fromMarker = false,
								isRoot     = isRoot,
								priority   = 40,
								dirOrder   = dirOrder,
							})
						elseif not hasActiveCmake then
							table.insert(candidates, {
								kind       = "ninja_external",
								backend    = "ninja",
								buildDir   = dir,
								artifact   = ninjaFile,
								mtime      = statMtime(ninjaFile),
								fromMarker = false,
								isRoot     = isRoot,
								priority   = 45,
								dirOrder   = dirOrder,
							})
						end
					end

					if makeFile then
						if makeIsPremake then
							local mkBackend = makeHead:find("GNU Make (Legacy)", 1, true) and "gmakelegacy" or "gmake"
							table.insert(candidates, {
								kind       = "premake",
								backend    = mkBackend,
								buildDir   = dir,
								artifact   = makeFile,
								mtime      = statMtime(makeFile),
								fromMarker = false,
								isRoot     = isRoot,
								priority   = 30,
								dirOrder   = dirOrder,
							})
						elseif not isRoot and not hasActiveCmake then
							table.insert(candidates, {
								kind       = "make_external",
								backend    = "make",
								buildDir   = dir,
								artifact   = makeFile,
								mtime      = statMtime(makeFile),
								fromMarker = false,
								isRoot     = false,
								priority   = 25,
								dirOrder   = dirOrder,
							})
						end
					end

					if vsFile and not hasActiveCmake then
						local vsBackend = inferVsActionFromSln(vsFile)
						if isIdeBackendRunnableOnHost(vsBackend, pathEnv, hasRunner) then
							table.insert(candidates, {
								kind       = "premake",
								backend    = vsBackend,
								buildDir   = dir,
								artifact   = vsFile,
								mtime      = statMtime(vsFile),
								fromMarker = false,
								isRoot     = isRoot,
								priority   = 20,
								dirOrder   = dirOrder,
							})
						end
					end

					if xcodeArtifact and not hasActiveCmake and isIdeBackendRunnableOnHost("xcode4", pathEnv, hasRunner) then
						table.insert(candidates, {
							kind       = "premake",
							backend    = "xcode4",
							buildDir   = dir,
							artifact   = xcodeArtifact,
							mtime      = statMtime(xcodeArtifact),
							fromMarker = false,
							isRoot     = isRoot,
							priority   = 15,
							dirOrder   = dirOrder,
						})
					end

					if codeliteFile and isIdeBackendRunnableOnHost("codelite", pathEnv, hasRunner) then
						table.insert(candidates, {
							kind       = "premake",
							backend    = "codelite",
							buildDir   = dir,
							artifact   = codeliteFile,
							mtime      = statMtime(codeliteFile),
							fromMarker = false,
							isRoot     = isRoot,
							priority   = 10,
							dirOrder   = dirOrder,
						})
					end
				end
			end
		end

		if #candidates == 0 then
			return nil
		end

		table.sort(candidates, function(a, b)
			if a.fromMarker ~= b.fromMarker then
				-- Marker in a configured build dir wins unless another dir has a strictly newer mtime
				if a.fromMarker and b.mtime <= a.mtime then return true end
				if b.fromMarker and a.mtime <= b.mtime then return false end
			end
			if a.isRoot ~= b.isRoot and a.mtime == b.mtime then
				return not a.isRoot
			end
			if a.mtime ~= b.mtime then
				return a.mtime > b.mtime
			end
			if a.priority ~= b.priority then
				return a.priority > b.priority
			end
			return a.dirOrder < b.dirOrder
		end)

		return candidates[1]
	end


	local function locateExternalRunnableExecutable(workDir, extBuildDir, opts, blCfg, tomlState)
		local requestedTarget = opts.target or _OPTIONS["target"]
		local exeNames = {}
		local function addName(n)
			if n and n ~= "" and not table.contains(exeNames, n) then
				table.insert(exeNames, n)
				if os.ishost("windows") and not n:lower():endswith(".exe") then
					table.insert(exeNames, n .. ".exe")
				end
			end
		end

		if requestedTarget and requestedTarget ~= "" then
			addName(requestedTarget)
		end

		if blCfg and p.blmake and p.blmake.direct then
			local rt = p.blmake.direct.findRunnableTarget(blCfg, requestedTarget)
			if rt then
				local directRel = p.blmake.direct.resolveTargetOutputPath(blCfg, rt)
				local directAbs = path.isabsolute(directRel) and directRel or path.join(workDir, directRel)
				if os.isfile(directAbs) then
					return directAbs
				end
				addName(rt.output ~= "" and rt.output or rt.name)
				addName(rt.name)
			end
		end

		local state = tomlState
		if not state and p.init and p.init.buildscan then
			state = p.init.buildscan.detect(workDir)
		end
		if state and state.step1 and state.step1.targets then
			for _, t in ipairs(state.step1.targets) do
				if requestedTarget and requestedTarget ~= "" then
					if t.name:lower() == requestedTarget:lower() then
						addName(t.targetName or t.name)
						addName(t.name)
					end
				elseif t.kind == "ConsoleApp" or t.kind == "WindowedApp" then
					addName(t.targetName or t.name)
					addName(t.name)
				end
			end
		end

		local modeDirs = { "", "Debug", "Release", "RelWithDebInfo", "MinSizeRel", "bin", "bin/Debug", "bin/Release" }
		local reqMode = tostring(opts.mode or _OPTIONS["mode"] or ""):lower()
		local mappedMode = (p.init.steps and p.init.steps.MODES[reqMode]) or nil
		if mappedMode then
			table.insert(modeDirs, 1, mappedMode)
			table.insert(modeDirs, 2, "bin/" .. mappedMode)
		end

		for _, ename in ipairs(exeNames) do
			for _, sub in ipairs(modeDirs) do
				local cand = (sub == "") and path.join(extBuildDir, ename) or path.join(extBuildDir, sub, ename)
				if os.isfile(cand) then
					return cand
				end
			end
			local rootBin = path.join(workDir, "bin", ename)
			if os.isfile(rootBin) then
				return rootBin
			end
		end

		if opts.commandRunner and #exeNames > 0 then
			return path.join(extBuildDir, exeNames[1])
		end
		return nil
	end


---
-- Smart `build` / `rebuild` / `run` pipeline:
-- 1. Honours `--direct` or `--backend=ACTION` (including `ninja`, `gmake`, `cmake`, `vs2022`, `xcode4`).
-- 2. Auto-detects any already-generated build system (`build/build.ninja`, `build/Makefile`,
--    `build/CMakeCache.txt`, Visual Studio `.sln`/`.slnx`, Xcode `.xcworkspace`/`.xcodeproj`,
--    or external Meson/Ninja/Make build directories) so `blmake build` and `blmake rebuild`
--    automatically invoke the active build system instead of overwriting it with Makefiles.
-- 3. Uses zero-clutter direct/incremental compilation for `blmake.lua` when no native build
--    system has been generated, or falls back to the best host backend for TOML/Premake configs.
-- 4. If `alsoRun` is true, executes the built runnable target and forwards CLI arguments.
---
	function init.buildAndRunProject(opts)
		opts = opts or {}
		local workDir = path.getabsolute(opts.workDir or os.getcwd())
		local configPath = opts.configPath
		local forceRebuild = opts.forceRebuild or (_OPTIONS["rebuild"] ~= nil)
		local forceDirect = opts.direct or (_OPTIONS["direct"] ~= nil)
		local requestedMode = (opts.mode or _OPTIONS["mode"] or ""):lower()
		local requestedTarget = opts.target or _OPTIONS["target"]
		local pathEnv = os.getenv("PATH") or ""

		local function quoteShell(s)
			return '"' .. tostring(s):gsub('"', '\\"') .. '"'
		end

		-- Collect forwarded runtime CLI arguments (`blmake run -- arg1 arg2` or `blmake run arg1 arg2`)
		local runArgs = {}
		if opts.runArgs then
			for _, a in ipairs(opts.runArgs) do table.insert(runArgs, a) end
		else
			if _ARGS then
				for _, a in ipairs(_ARGS) do table.insert(runArgs, a) end
			end
			if _PASSTHROUGH_ARGS then
				for _, a in ipairs(_PASSTHROUGH_ARGS) do table.insert(runArgs, a) end
			end
		end

		if not configPath then
			if not opts.workDir and _OPTIONS["file"] and _OPTIONS["file"] ~= "" then
				configPath = path.getabsolute(_OPTIONS["file"])
			else
				local searchList = (p.blmake and p.blmake.CONFIG_SEARCH_ORDER)
					or { "blmake.lua", "blmake.toml", "cmake-bns.toml", "premake.toml", "cmake-bns.lua", "premake5.lua", "premake4.lua" }
				for _, cand in ipairs(searchList) do
					local full = path.join(workDir, cand)
					if os.isfile(full) then
						configPath = full
						break
					end
				end
			end
		end

		local hasProjectConfig = (configPath ~= nil and os.isfile(configPath))
		local blCfg = nil
		local tomlState = nil

		if hasProjectConfig then
			if p.blmake and p.blmake.schema and p.blmake.schema.isBlmakeScript(configPath) then
				local blErr
				blCfg, blErr = p.blmake.schema.loadConfig(configPath)
				if not blCfg then
					io.stderr:write(tostring(blErr) .. "\n")
					return false
				end
			elseif path.hasextension(configPath, ".toml") then
				tomlState = init.loadTomlState(configPath)
				if not tomlState then
					return false
				end
			end
		end

		local rawExplicitBackend = opts.backend or _OPTIONS["backend"]
		local explicitBackend = (rawExplicitBackend and rawExplicitBackend ~= "")
			and init.resolveBackendName(rawExplicitBackend)
			or nil
		if explicitBackend == "direct" then
			forceDirect = true
			explicitBackend = nil
		end

		local configuredBackend = nil
		if not explicitBackend and not forceDirect then
			local rawCfgBackend = (blCfg and blCfg.backend ~= "" and blCfg.backend)
				or (tomlState and tomlState.step1 and tomlState.step1.workspace and tomlState.step1.workspace.backend)
				or nil
			if rawCfgBackend and rawCfgBackend ~= "" then
				local resolvedCfgBackend = init.resolveBackendName(rawCfgBackend)
				if resolvedCfgBackend == "direct" then
					forceDirect = true
				else
					configuredBackend = resolvedCfgBackend
				end
			end
		end

		local detected = nil
		if not explicitBackend and not forceDirect and not configuredBackend then
			detected = init.detectActiveBuildSystem(workDir, {
				configPath       = configPath,
				blCfg            = blCfg,
				tomlState        = tomlState,
				hasProjectConfig = hasProjectConfig,
				mode             = requestedMode,
				commandRunner    = opts.commandRunner,
			})
		end

		-- Fast zero-clutter direct/incremental compiler path:
		-- 1) Default for `blmake.lua` when no generated build system (`ninja`, `gmake`, `cmake`, etc.) is active
		-- 2) Available for `blmake.lua` AND `.toml` projects whenever `--direct` (or `backend = "direct"`) is set
		if not opts.commandRunner then
			if blCfg and p.blmake.shouldUseDirectCompiler(blCfg, {
				direct              = forceDirect,
				backend             = explicitBackend or configuredBackend,
				detectedBuildSystem = detected or false,
				commandRunner       = opts.commandRunner,
			}) then
				if opts.alsoRun then
					return p.blmake.direct.runProject(blCfg, runArgs, {
						forceRebuild = forceRebuild,
						target       = requestedTarget,
						mode         = requestedMode,
					})
				else
					return p.blmake.direct.executeBuild(blCfg, {
						forceRebuild = forceRebuild,
						target       = requestedTarget,
						mode         = requestedMode,
					})
				end
			elseif forceDirect and tomlState and p.blmake and p.blmake.schema and p.blmake.schema.configFromState then
				local synthCfg, synthErr = p.blmake.schema.configFromState(tomlState, workDir, configPath)
				if not synthCfg then
					io.stderr:write(tostring(synthErr) .. "\n")
					return false
				end
				if opts.alsoRun then
					return p.blmake.direct.runProject(synthCfg, runArgs, {
						forceRebuild = forceRebuild,
						target       = requestedTarget,
						mode         = requestedMode,
					})
				else
					return p.blmake.direct.executeBuild(synthCfg, {
						forceRebuild = forceRebuild,
						target       = requestedTarget,
						mode         = requestedMode,
					})
				end
			end
		end

		-- External or CMake build system execution (`--backend=cmake`, `CMakeCache.txt`, Meson/standalone `build.ninja`, or out-of-tree `Makefile`)
		local requestedCmake = (explicitBackend == "cmake" or configuredBackend == "cmake")
		if requestedCmake or (detected and detected.kind ~= "premake") then
			local extKind = requestedCmake and "cmake" or detected.kind
			local extBuildDir = (detected and detected.buildDir)
				or (blCfg and blCfg.buildDir ~= "" and path.join(workDir, blCfg.buildDir))
				or (tomlState and tomlState.step1 and tomlState.step1.workspace and path.join(workDir, tomlState.step1.workspace.buildDir or "build"))
				or path.join(workDir, "build")
			if not path.isabsolute(extBuildDir) then
				extBuildDir = path.getabsolute(path.join(workDir, extBuildDir))
			end

			local extCmd = nil
			if extKind == "cmake" then
				local cmLists = path.join(workDir, "CMakeLists.txt")
				if requestedCmake then
					if not p.blmake or not p.blmake.exportCmake({ workDir = workDir, configPath = configPath }) then
						return false
					end
				elseif hasProjectConfig and os.isfile(cmLists) and p.blmake and p.blmake.exportCmake then
					if readFileHead(cmLists, 128):find("# CMakeLists.txt generated by blmake", 1, true) then
						p.blmake.exportCmake({ workDir = workDir, configPath = configPath })
					end
				end

				local cmakeBin = resolveCmakeBinary(pathEnv) or (opts.commandRunner and "cmake" or nil)
				if not cmakeBin then
					if os.isfile(path.join(extBuildDir, "build.ninja")) then
						extKind = "ninja_external"
					elseif os.isfile(path.join(extBuildDir, "Makefile")) then
						extKind = "make_external"
					else
						io.stderr:write(string.format(
							"Error: CMake build selected in '%s', but 'cmake' was not found on PATH.\n",
							path.getrelative(workDir, extBuildDir)
						))
						return false
					end
				else
					local cmakeCfg = (requestedMode ~= "" and p.init.steps and p.init.steps.MODES[requestedMode]) or nil
					local needConfigure = not os.isfile(path.join(extBuildDir, "CMakeCache.txt"))
					local cfgCmd = nil
					if needConfigure then
						local btArg = cmakeCfg and (" -DCMAKE_BUILD_TYPE=" .. cmakeCfg) or ""
						local genArg = (resolveNinjaBinary(pathEnv) and not os.isfile(path.join(extBuildDir, "Makefile")))
							and " -G Ninja" or ""
						cfgCmd = string.format("%s -S %s -B %s%s%s", cmakeBin, quoteShell(workDir), quoteShell(extBuildDir), genArg, btArg)
					end

					local cleanArg = forceRebuild and " --clean-first" or ""
					local cfgArg = cmakeCfg and (" --config " .. cmakeCfg) or ""
					local tgtArg = (requestedTarget and requestedTarget ~= "") and (" --target " .. requestedTarget) or ""
					local jobs = (not opts.commandRunner and os.getnumcpus and os.getnumcpus() or 0)
					local jobsArg = (jobs and jobs > 1) and string.format(" -j %d", jobs) or ""
					local bldPart = string.format("%s --build %s%s%s%s%s", cmakeBin, quoteShell(extBuildDir), cleanArg, cfgArg, tgtArg, jobsArg)
					extCmd = cfgCmd and (cfgCmd .. " && " .. bldPart) or bldPart
				end
			end

			if extKind == "ninja_external" then
				local ninjaBin = resolveNinjaBinary(pathEnv) or (opts.commandRunner and "ninja" or nil)
				if not ninjaBin then
					io.stderr:write(string.format(
						"Error: Detected Ninja build files in '%s', but 'ninja' was not found on PATH.\n",
						path.getrelative(workDir, extBuildDir)
					))
					return false
				end
				local tgtArg = (requestedTarget and requestedTarget ~= "") and (" " .. requestedTarget) or ""
				if forceRebuild then
					extCmd = string.format("%s -C %s -t clean && %s -C %s%s", ninjaBin, quoteShell(extBuildDir), ninjaBin, quoteShell(extBuildDir), tgtArg)
				else
					extCmd = string.format("%s -C %s%s", ninjaBin, quoteShell(extBuildDir), tgtArg)
				end
			elseif extKind == "make_external" then
				local makeBin = resolveMakeBinary(pathEnv) or (opts.commandRunner and "make" or nil)
				if not makeBin then
					io.stderr:write(string.format(
						"Error: Detected Makefile in '%s', but 'make' was not found on PATH.\n",
						path.getrelative(workDir, extBuildDir)
					))
					return false
				end
				local rebArg = forceRebuild and " -B" or ""
				local jobs = (not opts.commandRunner and os.getnumcpus and os.getnumcpus() or 0)
				local jobsArg = (jobs and jobs > 1) and string.format(" -j%d", jobs) or ""
				local tgtArg = (requestedTarget and requestedTarget ~= "") and (" " .. requestedTarget) or ""
				extCmd = string.format("%s%s%s -C %s%s", makeBin, jobsArg, rebArg, quoteShell(extBuildDir), tgtArg)
			end

			printf("Building with `%s`...", extCmd)
			if opts.commandRunner then
				if not opts.commandRunner(extCmd) then
					return false
				end
			else
				local okExt = os.execute(extCmd)
				if not (okExt == true or okExt == 0) then
					print("Error: native build failed.")
					return false
				end
			end

			if opts.alsoRun then
				local exePath = locateExternalRunnableExecutable(workDir, extBuildDir, opts, blCfg, tomlState)
				if not exePath or (not opts.commandRunner and not os.isfile(exePath)) then
					print(string.format("Error: built executable '%s' not found.", tostring(exePath or requestedTarget or "app")))
					return false
				end
				local runParts = { quoteShell(exePath) }
				for _, ra in ipairs(runArgs) do
					table.insert(runParts, quoteShell(ra))
				end
				local runCmd = table.concat(runParts, " ")
				printf("Running %s...", path.getrelative(workDir, exePath))
				if opts.commandRunner then
					return opts.commandRunner(runCmd, exePath)
				end
				local okExe = os.execute(runCmd)
				return (okExe == true or okExe == 0), exePath
			end

			return true, extBuildDir
		end

		if not hasProjectConfig then
			local okImport, createdPath = init.importExistingBuild({
				workDir     = workDir,
				outputPath  = configPath or path.join(workDir, "cmake-bns.toml"),
				emitToml    = true,
				skipBackend = true,
				force       = true,
			})
			if not okImport then
				return false
			end
			configPath = createdPath
		end

		local backend = explicitBackend
			or configuredBackend
			or (detected and detected.backend)
			or nil
		if not backend then
			if resolveMakeBinary(pathEnv) then
				backend = "gmake"
			elseif resolveNinjaBinary(pathEnv) then
				backend = "ninja"
			elseif os.ishost("windows") and resolveMsbuildBinary(pathEnv) then
				backend = "vs2022"
			else
				backend = init.detectDefaultBackend()
			end
		end

		local okGen, genErr = init.runBackend(backend, configPath)
		if not okGen then
			p.error("%s", genErr)
			return false
		end

		-- Inspect baked workspace & projects to locate buildDir, config shortname, and target binary
		local chosenWks = nil
		for wks in p.global.eachWorkspace() do
			chosenWks = wks
			break
		end
		if not chosenWks then
			p.error("No workspace defined in '%s'.", path.getname(configPath))
			return false
		end

		local buildLocation = chosenWks.location or (detected and detected.buildDir) or path.join(workDir, "build")

		local targetPrj = nil
		for prj in p.workspace.eachproject(chosenWks) do
			if requestedTarget and prj.name:lower() == requestedTarget:lower() then
				targetPrj = prj
				break
			elseif not requestedTarget and not targetPrj then
				if chosenWks.startproject and prj.name == chosenWks.startproject then
					targetPrj = prj
				elseif prj.kind == "ConsoleApp" or prj.kind == "WindowedApp" then
					targetPrj = prj
				end
			end
		end
		if not targetPrj then
			for prj in p.workspace.eachproject(chosenWks) do
				targetPrj = prj
				break
			end
		end

		local chosenCfg = nil
		if targetPrj then
			if requestedMode == "" then
				local defWksCfg = p.config and p.config.getdefault and p.config.getdefault(chosenWks) or nil
				if defWksCfg then
					chosenCfg = p.project.getconfig(targetPrj, defWksCfg.buildcfg, defWksCfg.platform)
				end
			else
				for cfg in p.project.eachconfig(targetPrj) do
					if cfg.buildcfg and cfg.buildcfg:lower() == requestedMode then
						chosenCfg = cfg
						break
					end
				end
			end
			if not chosenCfg then
				for cfg in p.project.eachconfig(targetPrj) do
					chosenCfg = cfg
					break
				end
			end
		end

		local buildCmd = nil
		if backend == "gmake" or backend == "gmakelegacy" then
			local makeBin = resolveMakeBinary(pathEnv) or (opts.commandRunner and "make" or nil)
			if not makeBin then
				io.stderr:write("Error: GNU Make build selected, but 'make' was not found on PATH (install make, pass --direct, or pass --backend=ninja).\n")
				return false
			end
			local cfgArg = chosenCfg and chosenCfg.shortname and (" config=" .. chosenCfg.shortname) or ""
			local tgtArg = (requestedTarget and targetPrj) and (" " .. targetPrj.name) or ""
			local rebArg = forceRebuild and " -B" or ""
			local jobs = (not opts.commandRunner and os.getnumcpus and os.getnumcpus() or 0)
			local jobsArg = (jobs and jobs > 1) and string.format(" -j%d", jobs) or ""
			buildCmd = string.format("%s%s%s -C %s%s%s", makeBin, jobsArg, rebArg, quoteShell(buildLocation), cfgArg, tgtArg)
		elseif backend == "ninja" then
			local ninjaBin = resolveNinjaBinary(pathEnv) or (opts.commandRunner and "ninja" or nil)
			if not ninjaBin then
				io.stderr:write("Error: Ninja build selected, but 'ninja' was not found on PATH (install ninja, pass --direct, or pass --backend=gmake).\n")
				return false
			end
			local ninjaTgt = ""
			if requestedTarget and targetPrj and chosenCfg then
				local prjKey = (p.modules and p.modules.ninja and p.modules.ninja.key and p.modules.ninja.key(chosenCfg))
					or (chosenCfg.platform and (targetPrj.name .. "_" .. chosenCfg.buildcfg .. "_" .. chosenCfg.platform) or (targetPrj.name .. "_" .. chosenCfg.buildcfg))
				ninjaTgt = " " .. prjKey
			elseif chosenCfg and chosenCfg.buildcfg then
				local wksKey = chosenCfg.platform
					and (chosenCfg.buildcfg .. "_" .. chosenCfg.platform)
					or chosenCfg.buildcfg
				ninjaTgt = " " .. wksKey
			end
			if forceRebuild then
				buildCmd = string.format("%s -C %s -t clean && %s -C %s%s", ninjaBin, quoteShell(buildLocation), ninjaBin, quoteShell(buildLocation), ninjaTgt)
			else
				buildCmd = string.format("%s -C %s%s", ninjaBin, quoteShell(buildLocation), ninjaTgt)
			end
		elseif backend:sub(1, 2) == "vs" then
			local msbuildBin = resolveMsbuildBinary(pathEnv) or (opts.commandRunner and "msbuild" or nil)
			if not msbuildBin then
				io.stderr:write("Error: Visual Studio build selected, but 'msbuild' was not found on PATH (run from a VS Developer Command Prompt, pass --direct, or pass --backend=ninja).\n")
				return false
			end
			local slnExt = (backend == "vs2026") and ".slnx" or ".sln"
			local slnPath = path.join(buildLocation, chosenWks.name .. slnExt)
			local cfgProp = (chosenCfg and chosenCfg.buildcfg) and (" /p:Configuration=" .. chosenCfg.buildcfg) or ""
			local tgtProp = ""
			if requestedTarget and targetPrj then
				tgtProp = forceRebuild and (" /t:" .. targetPrj.name .. ":Rebuild") or (" /t:" .. targetPrj.name)
			elseif forceRebuild then
				tgtProp = " /t:Rebuild"
			end
			buildCmd = string.format("%s %s%s%s /m", msbuildBin, quoteShell(slnPath), tgtProp, cfgProp)
		elseif backend == "xcode4" then
			local xcodeBin = resolveXcodebuildBinary(pathEnv) or (opts.commandRunner and "xcodebuild" or nil)
			if not xcodeBin then
				io.stderr:write("Error: Xcode build selected, but 'xcodebuild' was not found on PATH (pass --direct, or pass --backend=ninja / --backend=gmake).\n")
				return false
			end
			local xcwsPath = path.join(buildLocation, chosenWks.name .. ".xcworkspace")
			local schemeName = (targetPrj and targetPrj.name) or chosenWks.name
			local cfgArg = (chosenCfg and chosenCfg.buildcfg) and (" -configuration " .. chosenCfg.buildcfg) or ""
			local actionVerbs = forceRebuild and "clean build" or "build"
			buildCmd = string.format("%s -workspace %s -scheme %s%s %s", xcodeBin, quoteShell(xcwsPath), quoteShell(schemeName), cfgArg, actionVerbs)
		elseif backend == "codelite" then
			local codeliteBin = resolveCodeliteBinary(pathEnv) or (opts.commandRunner and "codelite-make" or nil)
			if not codeliteBin then
				io.stderr:write("Error: CodeLite build selected, but 'codelite-make' was not found on PATH (pass --direct, or pass --backend=ninja / --backend=gmake).\n")
				return false
			end
			local clwsPath = path.join(buildLocation, chosenWks.name .. ".workspace")
			local cfgName = (chosenCfg and chosenCfg.buildcfg) or "Debug"
			local actFlag = forceRebuild and "--rebuild" or "--build"
			local prjArg = (requestedTarget and targetPrj) and (" --project=" .. quoteShell(targetPrj.name)) or ""
			buildCmd = string.format("%s --workspace=%s --config=%s%s %s", codeliteBin, quoteShell(clwsPath), quoteShell(cfgName), prjArg, actFlag)
		else
			p.error("`blmake build` supports gmake, ninja, cmake, vs*, xcode4, or codelite backends (got '%s').", backend)
			return false
		end

		printf("Building with `%s`...", buildCmd)
		if opts.commandRunner then
			if not opts.commandRunner(buildCmd) then
				return false
			end
		else
			local okBuild = os.execute(buildCmd)
			if not (okBuild == true or okBuild == 0) then
				print("Error: native build failed.")
				return false
			end
		end

		if opts.alsoRun then
			if not targetPrj or (targetPrj.kind ~= "ConsoleApp" and targetPrj.kind ~= "WindowedApp") then
				print("Error: no runnable executable target found in workspace.")
				return false
			end
			local exePath = chosenCfg and chosenCfg.buildtarget and chosenCfg.buildtarget.abspath or nil
			if not exePath or (not opts.commandRunner and not os.isfile(exePath)) then
				print(string.format("Error: built executable '%s' not found.", tostring(exePath or targetPrj.name)))
				return false
			end

			local runParts = { quoteShell(exePath) }
			for _, ra in ipairs(runArgs) do
				table.insert(runParts, quoteShell(ra))
			end
			local runCmd = table.concat(runParts, " ")
			printf("Running %s...", path.getrelative(workDir, exePath))
			if opts.commandRunner then
				return opts.commandRunner(runCmd, exePath)
			end
			local okExe = os.execute(runCmd)
			return (okExe == true or okExe == 0), exePath
		end

		return true, chosenCfg and chosenCfg.buildtarget and chosenCfg.buildtarget.abspath or configPath
	end


	newaction {
		trigger     = "build",
		shortname   = "Configure & Compile Project",
		description = "Compile project using the active build system (auto-detects Ninja/Make/CMake/VS/Xcode, or direct)",

		execute = function()
			if not init.buildAndRunProject({ alsoRun = false }) then
				os.exit(1)
			end
		end
	}


	newaction {
		trigger     = "run",
		shortname   = "Configure, Compile & Run Executable",
		description = "Compile using the active build system (if needed) and run the executable target",

		execute = function()
			if not init.buildAndRunProject({ alsoRun = true }) then
				os.exit(1)
			end
		end
	}
