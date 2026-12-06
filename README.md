# blmake

A straightforward build tool for C/C++!

**Note:** This tool mainly works on Unix-like systems. I will try to build in functionality for Windows, but since it is more common to compile via IDE on Windows, the behavior will likely be limited to generating build files.

## About

`blmake` is the third and final project in my series of build tools. The other two (`blrun` and `blbld`), are meant for smaller projects in various languages, while blmake is designed for larger, more complex projects primarily in C/C++. Although blmake has a steeper learning curve, it offers more functionality for situations where the other tools fall short, yet is still far simpler than traditional build tools. 
*Note:* These tools are most stable on MacOS, as that is what they are developed on. I will attempt to keep them working on Windows and Linux as well, but behavior may be unpredictable at times, and may not even work at all. Please use with caution.
Here is a quick overview of all three tools:
 - `blrun`: 
     - The smallest of the build tools. 
     - Use for small compiled projects that don't include external dependencies. 
     - There may be several files.
     - There is only a command to compile and run the project.
 - `blbld`: 
     - A moderate sized build tool. 
     - Use for projects that may have extra includes (-I) or for projects with a slightly more in depth directory structure. 
     - There may be several files and basic dependencies, like an extra Include path.
     - There are more commands to compile individual files, compile everything to an object file (.o), compile everything directly, etc. 
 - `blmake` (this project):
     - The largest of the build tools.
     - Use for projects that would normally warrant the usage of something like Make.
     - Rather than defining its own custom syntax, `blmake` expects a Lua file called `blmake.lua` defining a `Build` table.
     - There are commands to generate this config file with auto-detected project defaults (`src/`, `include/`, compiler, language standard, and source files):
       - Run `blmake gen [option]` (`--force` / `-f` to overwrite an existing `blmake.lua`).
       - The preset options are: `full` (default), `build`, `simple`, `tiny`, and `test`. All presets share the same unified `Build` schema so you can add fields freely as your project grows.
       - Run `blmake align` to neatly align inline `--` comments in `blmake.lua`.
     - After generating `blmake.lua`, you can export build/IDE configs directly from it:
       - Premake5: `blmake gen premake` or `blmake premake` (generates `premake5.lua`).
       - CMake: `blmake gen cmake` or `blmake cmake` (generates `CMakeLists.txt`).
       - Clangd / LSP: `blmake gen compile_commands` or `blmake compdb` (generates `compile_commands.json`).
     - There are commands to generate a file watcher for your project using a blmake.lua config file.
       - The command to generate the watcher directory is `blmake watch`.
       - The build tool will automatically run incremental builds if it detects the presence of a watcher directory.
       - The file watcher depends on a file it generates called 'prev.json'. If the data kept in this file becomes corrupted, it will no longer function properly. To reset 'prev.json', run `blmake watch clean`.
     - *Note:* The command `blmake` is not available by default on your system. You will need to build the project, rename the binary, and give it executable permissions to use it in this way.
	
