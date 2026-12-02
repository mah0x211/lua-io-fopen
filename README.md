# lua-io-fopen

[![test](https://github.com/mah0x211/lua-io-fopen/actions/workflows/test.yml/badge.svg)](https://github.com/mah0x211/lua-io-fopen/actions/workflows/test.yml)
[![codecov](https://codecov.io/gh/mah0x211/lua-io-fopen/branch/master/graph/badge.svg)](https://codecov.io/gh/mah0x211/lua-io-fopen)

Open a Lua file handle from a pathname or an existing file descriptor.


## Installation

```
luarocks install io-fopen
```

---

## f, err = fopen( file [, mode] )

On Lua 5.2 and later, opening a file requires one free descriptor. Lua 5.1 and LuaJIT also use `io.tmpfile()` while creating the file handle.

**Parameters**

- `file` is a pathname string or an integer file descriptor in the range `0..INT_MAX`.
- `mode` is a string. An omitted or `nil` mode defaults to `'r'`.

| Mode | Access | Effect when opening a pathname |
| --- | --- | --- |
| `'r'` | Read | Opens an existing file |
| `'w'` | Write | Creates or truncates the file |
| `'a'` | Write at the end | Creates the file if needed |
| `'r+'` | Read and write | Opens an existing file |
| `'w+'` | Read and write | Creates or truncates the file |
| `'a+'` | Read and append | Creates the file if needed |

Mode extensions are handled by the underlying C library.

**Returns**

- On success, returns a standard Lua file handle.
- On failure, returns `nil` and an error object from [lua-errno](https://github.com/mah0x211/lua-errno). Directory inputs return `EISDIR`. Negative or out-of-range integer descriptors return `EBADF`. A NUL byte in a pathname or mode returns `EINVAL`.
- Arguments of the wrong type raise a Lua argument error.

**Opening an existing descriptor**

`fopen(fd, mode)` duplicates `fd` with `dup()` and gives the returned handle ownership of the duplicate. Keep the original descriptor open until the call returns. After that, the original descriptor and the returned handle can be closed independently.

The requested mode must be compatible with the descriptor's access mode. The modes `'w'` and `'w+'` preserve the existing contents when opening a descriptor. The original and duplicate share the file offset and file status flags, while each stream can buffer I/O independently.

The duplicate starts with `FD_CLOEXEC` cleared. It stays open across a successful `exec` unless the flag is set on the duplicate.


## Usage

```lua
local fopen = require('io.fopen')
local fileno = require('io.fileno')

-- open a file
local f = assert(fopen('./test.txt'))

-- new file handle from the file descriptor
-- file descriptor is duplicated with the `dup` syscall
local fd = fileno(f)
local newf = assert(fopen(fd))
print(fileno(newf))
assert(newf:close())
assert(f:close())
```
