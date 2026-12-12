--
-- _clean.lua
-- The "clean" action: removes built binaries, incremental `.blmake/` caches,
-- and generated build directories.
--

	premake.clean = {}

	newaction {
		trigger     = "clean",
		description = "Remove built binaries, incremental caches, and generated build files",

		execute = function()
			if premake.blmake and premake.blmake.cleanWorkspace then
				premake.blmake.cleanWorkspace(os.getcwd())
			end
		end
	}
