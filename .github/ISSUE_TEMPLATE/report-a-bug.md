---
name: Report a bug
about: Something need fixing or improvement? Let us know!
title: ''
labels: bug
assignees: ''

---

**What seems to be the problem?**
A clear description of the bug, including exact error messages or unexpected output.

**What did you expect to happen?**
A clear description of the expected behavior.

**How can we reproduce this?**
Provide a minimal `blmake.lua` or `cmake-bns.toml` and the exact `blmake` subcommand run.

- [ ] Direct / Incremental Build (`blmake build` / `blmake watch`)
- [ ] CMake Export (`blmake cmake`)
- [ ] Premake Export (`blmake premake`)
- [ ] GNU Makefile (`blmake gmake`)
- [ ] Ninja (`blmake ninja`)
- [ ] Visual Studio (`blmake vs2022`)
- [ ] Xcode (`blmake xcode4`)
- [ ] CodeLite (`blmake codelite`)
- [ ] Compilation Database (`blmake compdb`)
- [ ] Config Generator / Wizard (`blmake gen` / `blmake init` / `blmake edit`)
- [ ] Other (please list below)

**What version and platform are you using?**
Run `blmake --version` and list your OS and compiler.
