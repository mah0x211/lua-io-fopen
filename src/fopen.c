/**
 *  Copyright (C) 2022 Masatoshi Fukunaga
 *
 *  Permission is hereby granted, free of charge, to any person obtaining a copy
 *  of this software and associated documentation files (the "Software"), to
 *  deal in the Software without restriction, including without limitation the
 *  rights to use, copy, modify, merge, publish, distribute, sublicense,
 *  and/or sell copies of the Software, and to permit persons to whom the
 *  Software is furnished to do so, subject to the following conditions:
 *
 *  The above copyright notice and this permission notice shall be included in
 *  all copies or substantial portions of the Software.
 *
 *  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 *  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 *  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE
 *  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 *  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
 *  FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
 *  DEALINGS IN THE SOFTWARE.
 *
 */
// depend
#include "lauxhlib.h"
#include "lua_errno.h"
// lua
#include <lauxlib.h>
// system
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static inline FILE *fd2fp(int fd, const char *mode)
{
    FILE *fp = NULL;
    int err  = 0;

    // duplicate a fd
    if ((fd = dup(fd)) == -1) {
        return NULL;
    } else if ((fp = fdopen(fd, mode))) {
        return fp;
    }
    err = errno;
    close(fd);
    errno = err;

    return NULL;
}

static inline int open_error(lua_State *L, int err)
{
    lua_pushnil(L);
    lua_errno_new(L, err, "fopen");
    return 2;
}

#if LUA_VERSION_NUM >= 502
typedef luaL_Stream file_handle_t;

static int close_file_lua(lua_State *L)
{
    luaL_Stream *stream = lua_touserdata(L, 1);
    FILE *fp            = stream->f;
    stream->f           = NULL;
    errno               = 0;
    return luaL_fileresult(L, fclose(fp) == 0, NULL);
}

static inline file_handle_t *new_file_handle(lua_State *L)
{
    luaL_Stream *stream = lua_newuserdata(L, sizeof(*stream));
    *stream             = (luaL_Stream){0};
    lua_pushvalue(L, lua_upvalueindex(1));
    lua_setmetatable(L, -2);
    return stream;
}

static inline void set_file_handle(file_handle_t *stream, FILE *fp)
{
    if (fp) {
        stream->f      = fp;
        stream->closef = close_file_lua;
    }
}
#else
typedef FILE *file_handle_t;

static inline file_handle_t *new_file_handle(lua_State *L)
{
    const int nargs     = lua_gettop(L);
    file_handle_t *file = NULL;
    int err             = 0;

    // Keep the pathname and mode rooted across the Lua call.
    lua_pushvalue(L, lua_upvalueindex(1));
    lua_call(L, 0, LUA_MULTRET);
    err = errno;
    if (lua_gettop(L) != nargs + 1) {
        if (lua_type(L, nargs + 3) == LUA_TNUMBER) {
            lua_Number code = lua_tonumber(L, nargs + 3);
            if (code > 0 && code <= (double)INT_MAX && code == (int)code) {
                err = (int)code;
            }
        }
        errno = err;
        return NULL;
    }
    file = luaL_checkudata(L, -1, LUA_FILEHANDLE);
    if (!*file) {
        luaL_error(L, "io.tmpfile returned a closed file");
    }
    return file;
}

static inline void set_file_handle(file_handle_t *file, FILE *fp)
{
    FILE *tmpfp = *file;
    *file       = fp;
    fclose(tmpfp);
}
#endif

static inline int open_result(lua_State *L, file_handle_t *file, FILE *fp)
{
    const int err = errno;
    set_file_handle(file, fp);
    return fp ? 1 : open_error(L, err);
}

static inline int isfile(int fd)
{
    struct stat buf = {0};
    if (fstat(fd, &buf) == -1) {
        return 0;
    }
    if (S_ISDIR(buf.st_mode)) {
        errno = EISDIR;
        return 0;
    }
    return 1;
}

static int fdopen_lua(lua_State *L)
{
    size_t mode_len         = 0;
    const lua_Integer value = lauxh_checkinteger(L, 1);
    const char *mode        = lauxh_optlstring(L, 2, "r", &mode_len);
    int fd                  = -1;
    file_handle_t *file     = NULL;

    if (value < 0 || value > INT_MAX) {
        return open_error(L, EBADF);
    }
    if (memchr(mode, '\0', mode_len)) {
        return open_error(L, EINVAL);
    }
    fd = (int)value;
    if (!isfile(fd)) {
        return open_error(L, errno);
    }
    file = new_file_handle(L);
    if (!file) {
        return open_error(L, errno);
    }
    return open_result(L, file, fd2fp(fd, mode));
}

static int fopen_lua(lua_State *L)
{
    if (lua_type(L, 1) == LUA_TSTRING) {
        size_t path_len      = 0;
        size_t mode_len      = 0;
        const char *pathname = lauxh_checklstring(L, 1, &path_len);
        const char *mode     = lauxh_optlstring(L, 2, "r", &mode_len);

        if (!memchr(pathname, '\0', path_len) &&
            !memchr(mode, '\0', mode_len)) {
            file_handle_t *file = new_file_handle(L);
            FILE *fp            = NULL;

            if (!file) {
                return open_error(L, errno);
            }
            fp = fopen(pathname, mode);
            if (fp && !isfile(fileno(fp))) {
                const int err = errno;
                fclose(fp);
                errno = err;
                fp    = NULL;
            }
            return open_result(L, file, fp);
        }
        return open_error(L, EINVAL);
    }
    return fdopen_lua(L);
}

LUALIB_API int luaopen_io_fopen(lua_State *L)
{
    lua_errno_loadlib(L);

#if LUA_VERSION_NUM >= 502
    luaL_getmetatable(L, LUA_FILEHANDLE);
    if (!lua_istable(L, -1)) {
        return luaL_error(L, "standard Lua file handle metatable not found");
    }
    lua_pushcclosure(L, fopen_lua, 1);
    return 1;
#else
    lauxh_getglobal(L, "io");
    if (lua_istable(L, -1)) {
        lua_pushliteral(L, "tmpfile");
        lua_rawget(L, -2);
        if (lua_isfunction(L, -1)) {
            lua_pushcclosure(L, fopen_lua, 1);
            return 1;
        }
    }
    return luaL_error(L, "\"io.tmpfile\" function not found");
#endif
}
