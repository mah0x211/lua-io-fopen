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
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

static inline FILE *fd2fp(int fd, const char *mode)
{
    FILE *fp = NULL;

    // duplicate a fd
    if ((fd = dup(fd)) == -1) {
        return NULL;
    } else if ((fp = fdopen(fd, mode))) {
        return fp;
    }
    const int err = errno;
    close(fd);
    errno = err;

    return NULL;
}

static inline FILE **check_tmpfile(lua_State *L)
{
#if LUA_VERSION_NUM >= 502
    luaL_Stream *stream = luaL_checkudata(L, -1, LUA_FILEHANDLE);
    if (!stream->closef || !stream->f) {
        luaL_error(L, "io.tmpfile returned a closed file");
    }
    return &stream->f;
#else
    FILE **tmpfp = luaL_checkudata(L, -1, LUA_FILEHANDLE);
    if (!*tmpfp) {
        luaL_error(L, "io.tmpfile returned a closed file");
    }
    return tmpfp;
#endif
}

static inline int swap_fp(lua_State *L, FILE **tmpfp, FILE *fp)
{
    const int err = errno;
    FILE *oldfp   = *tmpfp;
    *tmpfp        = fp;
#if LUA_VERSION_NUM >= 502
    if (!fp) {
        luaL_Stream *stream = lua_touserdata(L, -1);
        stream->closef      = NULL;
    }
#endif
    fclose(oldfp);
    if (!fp) {
        lua_pushnil(L);
        lua_errno_new(L, err, "fopen");
        return 2;
    }
    return 1;
}

// Keep the pathname and mode rooted across the Lua call.
#define MKSTEMP_LUA(L)                                                         \
    do {                                                                       \
        int nargs = lua_gettop((L));                                           \
        lua_pushvalue((L), lua_upvalueindex(1));                               \
        lua_call((L), 0, LUA_MULTRET);                                         \
        if (lua_gettop((L)) != nargs + 1) {                                    \
            lua_pushnil((L));                                                  \
            lua_errno_new((L), errno, "fopen");                                \
            return 2;                                                          \
        }                                                                      \
    } while (0)

static inline int isfile(int fd)
{
    struct stat buf = {0};
    switch (fd) {
    case STDIN_FILENO:
    case STDERR_FILENO:
    case STDOUT_FILENO:
        return 1;

    default:
        if (fstat(fd, &buf) == -1) {
            // got error
            return 0;
        }
        switch (buf.st_mode & S_IFMT) {
        case S_IFDIR: // directory
            errno = EISDIR;
            return 0;

        case S_IFREG:  // file
        case S_IFCHR:  // character device
        case S_IFBLK:  // block device
        case S_IFSOCK: // socket
        case S_IFIFO:  // fifo
        // case S_IFLNK:  // NOTE:  cannot open a descriptor from symbolic link
        default:
            return 1;
        }
    }
}

static int fdopen_lua(lua_State *L)
{
    int fd           = lauxh_checkinteger(L, 1);
    const char *mode = lauxh_optstring(L, 2, "r");

    if (!isfile(fd)) {
        lua_pushnil(L);
        lua_errno_new(L, errno, "fopen");
        return 2;
    }
    MKSTEMP_LUA(L);
    FILE **tmpfp = check_tmpfile(L);
    return swap_fp(L, tmpfp, fd2fp(fd, mode));
}

static int fopen_lua(lua_State *L)
{
    if (lua_type(L, 1) == LUA_TSTRING) {
        const char *pathname = lauxh_checkstring(L, 1);
        const char *mode     = lauxh_optstring(L, 2, "r");

        MKSTEMP_LUA(L);
        FILE **tmpfp = check_tmpfile(L);
        FILE *fp     = fopen(pathname, mode);
        if (fp && !isfile(fileno(fp))) {
            const int err = errno;
            fclose(fp);
            errno = err;
            fp    = NULL;
        }
        return swap_fp(L, tmpfp, fp);
    }
    return fdopen_lua(L);
}

LUALIB_API int luaopen_io_fopen(lua_State *L)
{
    lua_errno_loadlib(L);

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
}
