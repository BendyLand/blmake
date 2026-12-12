/**
 * \file   os_setenv.c
 * \brief  Set or unset an environment variable in the current process.
 */

#include <stdlib.h>
#include "premake.h"

int os_setenv(lua_State* L)
{
#if PLATFORM_WINDOWS
	const wchar_t* value = lua_isnoneornil(L, 2) ? L"" : luaL_checkconvertstring(L, 2);
	const wchar_t* name = luaL_checkconvertstring(L, 1);
	int rc = _wputenv_s(name, value);
	lua_pushboolean(L, rc == 0);
	return 1;
#else
	const char* name = luaL_checkstring(L, 1);
	int rc;
	if (lua_isnoneornil(L, 2))
	{
		rc = unsetenv(name);
	}
	else
	{
		const char* value = luaL_checkstring(L, 2);
		rc = setenv(name, value, 1);
	}
	lua_pushboolean(L, rc == 0);
	return 1;
#endif
}
