/**
 * \file   os_hashfile.c
 * \brief  Fast 64-bit FNV-1a file and string hashing for incremental builds.
 */

#include <stdio.h>
#include <stdint.h>
#include "premake.h"

#define FNV1A_64_OFFSET 14695981039346656037ULL
#define FNV1A_64_PRIME  1099511628211ULL

static uint64_t fnv1a_update(uint64_t hash, const unsigned char* data, size_t len)
{
	size_t i;
	for (i = 0; i < len; ++i)
	{
		hash ^= (uint64_t)data[i];
		hash *= FNV1A_64_PRIME;
	}
	return hash;
}

static void format_hex64(uint64_t val, char out[17])
{
	static const char hex[] = "0123456789abcdef";
	int i;
	for (i = 15; i >= 0; --i)
	{
		out[i] = hex[val & 0x0f];
		val >>= 4;
	}
	out[16] = '\0';
}

int string_fnv1a(lua_State* L)
{
	size_t len = 0;
	const char* str = luaL_checklstring(L, 1, &len);
	uint64_t h = fnv1a_update(FNV1A_64_OFFSET, (const unsigned char*)str, len);
	char hex[17];
	format_hex64(h, hex);
	lua_pushlstring(L, hex, 16);
	return 1;
}

int os_hashfile(lua_State* L)
{
	FILE* fp;
	unsigned char buf[8192];
	size_t n;
	uint64_t h = FNV1A_64_OFFSET;
	char hex[17];

#if PLATFORM_WINDOWS
	const wchar_t* path = luaL_checkconvertstring(L, 1);
	fp = _wfopen(path, L"rb");
#else
	const char* path = luaL_checkstring(L, 1);
	fp = fopen(path, "rb");
#endif

	if (!fp)
	{
		lua_pushnil(L);
		return 1;
	}

	while ((n = fread(buf, 1, sizeof(buf), fp)) > 0)
	{
		h = fnv1a_update(h, buf, n);
	}

	if (ferror(fp))
	{
		fclose(fp);
		lua_pushnil(L);
		return 1;
	}

	fclose(fp);
	format_hex64(h, hex);
	lua_pushlstring(L, hex, 16);
	return 1;
}
