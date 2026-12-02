local assert = require('assert')
local errno = require('errno')
local errno_set = require('errno.set')
local fopen = require('io.fopen')
local fileno = require('io.fileno')

local testfuncs = {}
local testcase = setmetatable({}, {
    __newindex = function(_, name, func)
        if testfuncs[name] then
            error(string.format('testcase.%s is already defined', name), 2)
        end
        testfuncs[name] = true
        testfuncs[#testfuncs + 1] = {
            name = name,
            func = func,
        }
    end,
})

function testcase.fd_to_file()
    local f = assert(io.tmpfile())
    assert(f:write('hello'))
    assert(f:flush())

    -- test that wraps a fd to new lua file handle
    local fd = fileno(f)
    local newf = assert(fopen(fd, 'a+'))
    assert.not_equal(fileno(newf), fd)
    f:close()

    -- confirm that data can be written
    assert(newf:write(' world!'))
    assert(newf:seek('set', 0))
    assert.equal(newf:read('*a'), 'hello world!')
    newf:close()
end

function testcase.fd_to_file_without_mode()
    -- test that convert to file without mode argument
    local f = assert(io.tmpfile())
    local fd = fileno(f)
    local newf = assert(fopen(fd))

    -- confirm that data cannot be written
    assert(not newf:write(' world!'))
    newf:close()
end

function testcase.pathname_to_file()
    local f = assert(io.open('test/example.txt', 'w+'))
    assert(f:write('hello'))
    f:close()

    -- test that open a file
    f = assert(fopen('test/example.txt', 'a+'))
    -- confirm that data can be written
    assert(f:write(' world!'))
    assert(f:seek('set', 0))
    assert.equal(f:read('*a'), 'hello world!')
    f:close()
end

function testcase.pathname_to_file_without_mode()
    local f = assert(io.open('test/example.txt', 'w+'))
    assert(f:write('hello'))
    f:close()

    -- test that open a file
    f = assert(fopen('test/example.txt'))
    -- confirm that data cannot be written
    assert(not f:write(' world!'))
    f:close()
end

function testcase.invalid_fd()
    -- test that return error if fd is invalid
    local f, err = fopen(-1)
    assert.is_nil(f)
    assert.equal(err.type, errno.EBADF)

    -- test that return error if not file fd
    f = assert(io.open('test/'))
    f, err = fopen(fileno(f))
    assert.is_nil(f)
    assert.equal(err.type, errno.EISDIR)
end

if math.maxinteger and math.maxinteger > 4294967296 then
    function testcase.rejects_fd_outside_int_range()
        local source = assert(io.open('test/fopen_test.lua'))
        local fd = fileno(source)
        for _, value in ipairs({ fd + 4294967296, fd - 4294967296 }) do
            local f, err = fopen(value)
            if f then
                assert(f:close())
            end
            assert.is_nil(f)
            assert.equal(err.type, errno.EBADF)
        end
        assert.equal(source:read(5), 'local')
        assert(source:close())
    end
end

function testcase.invalid_pathname()
    -- test that return error if pathname points to directory
    local f, err = fopen('test/')
    assert.is_nil(f)
    assert.equal(err.type, errno.EISDIR)

    -- test that return error if pathname is not found
    f, err = fopen('test/noent.txt')
    assert.is_nil(f)
    assert.equal(err.type, errno.ENOENT)
end

function testcase.invalid_mode()
    -- test that return error if mode is invalid
    local f, err = fopen(1, 'hello')
    assert.is_nil(f)
    assert.equal(err.type, errno.EINVAL)
end

function testcase.rejects_nul_in_path_and_mode()
    local path = os.tmpname()
    local source = assert(io.open(path, 'w+'))
    assert(source:write('preserved'))
    assert(source:flush())
    local cases = {
        { path .. '\0ignored', 'w' },
        { path, 'w\0ignored' },
        { fileno(source), 'w\0ignored' },
    }

    local ok, failure = pcall(function()
        for _, case in ipairs(cases) do
            local f, err = fopen(case[1], case[2])
            if f then
                assert(f:close())
            end
            local check = assert(io.open(path))
            local contents = check:read('*a')
            assert(check:close())
            assert.equal(contents, 'preserved')
            assert.is_nil(f)
            assert.equal(err.type, errno.EINVAL)
        end
    end)
    assert(source:close())
    assert(os.remove(path))
    assert(ok, failure)
end

function testcase.gc_closes_files_opened_from_path_and_fd()
    local path = 'test/fopen_test.lua'
    local source = assert(io.open(path))
    for _, input in ipairs({ path, fileno(source) }) do
        local fd
        do
            local file = assert(fopen(input))
            fd = fileno(file)
        end
        collectgarbage('collect')
        local file, err = fopen(fd)
        assert.is_nil(file)
        assert.equal(err.type, errno.EBADF)
    end
    assert.equal(source:read(5), 'local')
    assert(source:close())
end

if _VERSION ~= 'Lua 5.1' then
    function testcase.opens_path_and_fd_without_tmpfile()
        local tmpfile = io.tmpfile
        local loaded = package.loaded['io.fopen']
        _G.io.tmpfile = nil
        package.loaded['io.fopen'] = nil
        local ok, err = pcall(function()
            local open = require('io.fopen')
            local path = 'test/fopen_test.lua'
            local source = assert(io.open(path))
            local from_path = assert(open(path))
            local from_fd = assert(open(fileno(source)))
            assert.not_equal(fileno(from_fd), fileno(source))
            assert(source:close())
            for _, file in ipairs({ from_path, from_fd }) do
                assert.equal(io.type(file), 'file')
                assert.equal(file:read(5), 'local')
                assert(file:close())
                assert.equal(io.type(file), 'closed file')
            end
        end)
        _G.io.tmpfile = tmpfile
        package.loaded['io.fopen'] = loaded
        assert(ok, err)
    end

    function testcase.requires_standard_file_metatable()
        local registry = debug.getregistry()
        local mt = registry['FILE*']
        local loaded = package.loaded['io.fopen']
        collectgarbage('stop')
        registry['FILE*'] = nil
        package.loaded['io.fopen'] = nil
        local ok, err = pcall(require, 'io.fopen')
        registry['FILE*'] = mt
        package.loaded['io.fopen'] = loaded
        collectgarbage('restart')
        assert(not ok)
        assert.match(err, 'standard Lua file handle metatable not found')
    end
end

if _VERSION == 'Lua 5.4' then
    function testcase.closes_file_at_end_of_scope()
        local open_and_close = assert(load([[
            local open = ...
            local file <close> = assert(open('test/fopen_test.lua'))
            assert(io.type(file) == 'file')
            return file
        ]]))
        assert.equal(io.type(open_and_close(fopen)), 'closed file')
    end
end

if _VERSION == 'Lua 5.1' then
    function testcase.keeps_arguments_alive_during_tmpfile()
        local tmpfile = io.tmpfile
        local path = os.tmpname()
        local source = assert(io.open(path, 'w+'))
        local inputs = { path, fileno(source) }
        local seen = {}

        _G.io.tmpfile = function()
            -- Check the C caller's roots without depending on when GC runs.
            local _, input = debug.getlocal(2, 1)
            local _, mode = debug.getlocal(2, 2)
            seen[#seen + 1] = { input, mode }
            return tmpfile()
        end
        package.loaded['io.fopen'] = nil
        local ok, err = pcall(function()
            local open = require('io.fopen')
            for _, input in ipairs(inputs) do
                local file = assert(open(input, 'r'))
                assert(file:close())
            end
        end)

        _G.io.tmpfile = tmpfile
        package.loaded['io.fopen'] = nil
        fopen = require('io.fopen')
        assert(source:close())
        assert(os.remove(path))
        assert(ok, err)
        for i, input in ipairs(inputs) do
            assert.equal(seen[i][1], input)
            assert.equal(seen[i][2], 'r')
        end
    end

    function testcase.reload_preserves_tmpfile_for_existing_functions()
        local tmpfile = io.tmpfile
        local src = assert(tmpfile())
        local fd = fileno(src)
        local calls = {}

        local function reload(factory)
            _G.io.tmpfile = factory
            package.loaded['io.fopen'] = nil
            return require('io.fopen')
        end

        local ok, err = pcall(function()
            local first = reload(function()
                calls[#calls + 1] = 'first'
                return tmpfile()
            end)
            local second = reload(function()
                calls[#calls + 1] = 'second'
                return tmpfile()
            end)
            assert(assert(first(fd)):close())
            assert(assert(second(fd)):close())

            assert.throws(reload, nil)
            assert(assert(first(fd)):close())
            assert(assert(second(fd)):close())
        end)

        fopen = reload(tmpfile)
        assert(src:close())
        assert(ok, err)
        assert.equal(table.concat(calls, ','), 'first,second,first,second')
    end

    function testcase.closes_tmpfile_when_open_fails()
        local tmpfile = io.tmpfile
        local source = assert(tmpfile())
        local temporary
        local cases = {
            { 'test/noent.txt', 'r', errno.ENOENT },
            { 'test/', 'r', errno.EISDIR },
            { fileno(source), 'hello', errno.EINVAL },
        }

        _G.io.tmpfile = function()
            temporary = assert(tmpfile())
            return temporary
        end
        package.loaded['io.fopen'] = nil
        local ok, err = pcall(function()
            local open = require('io.fopen')
            for _, case in ipairs(cases) do
                local file, open_err = open(case[1], case[2])
                assert.is_nil(file)
                assert.equal(open_err.type, case[3])
                assert.equal(io.type(temporary), 'closed file')
            end
            assert(source:write('still open'))
        end)

        _G.io.tmpfile = tmpfile
        package.loaded['io.fopen'] = nil
        fopen = require('io.fopen')
        if io.type(temporary) == 'file' then
            assert(temporary:close())
        end
        assert(source:close())
        assert(ok, err)
    end

    function testcase.rejects_closed_tmpfile()
        local tmpfile = io.tmpfile
        local closed = assert(tmpfile())
        assert(closed:close())

        local loaded = package.loaded['io.fopen']
        _G.io.tmpfile = function()
            return closed
        end
        package.loaded['io.fopen'] = nil
        local ok, open = pcall(require, 'io.fopen')
        _G.io.tmpfile = tmpfile
        package.loaded['io.fopen'] = loaded
        assert(ok, open)

        local err = assert.throws(open, 'test/noent.txt')
        assert.match(err, 'io.tmpfile returned a closed file')
    end

    function testcase.error_from_io_tmpfile()
        local tmpfile = io.tmpfile
        local loaded = package.loaded['io.fopen']

        _G.io.tmpfile = function()
            errno_set(errno.EMFILE.code)
            return nil, 'failed'
        end
        package.loaded['io.fopen'] = nil
        local ok, open = pcall(require, 'io.fopen')
        _G.io.tmpfile = tmpfile
        package.loaded['io.fopen'] = loaded
        assert(ok, open)

        for _, input in ipairs({ 'test/fopen_test.lua', 1 }) do
            local f, err = open(input)
            assert.is_nil(f)
            assert.equal(err.type, errno.EMFILE)
        end
    end

    function testcase.uses_errno_returned_by_io_tmpfile()
        local tmpfile = io.tmpfile
        local loaded = package.loaded['io.fopen']
        local code
        _G.io.tmpfile = function()
            errno_set(errno.EIO.code)
            return nil, 'failed', code
        end
        package.loaded['io.fopen'] = nil
        local ok, open = pcall(require, 'io.fopen')
        _G.io.tmpfile = tmpfile
        package.loaded['io.fopen'] = loaded
        assert(ok, open)

        for _, case in ipairs({
            { errno.EMFILE.code, errno.EMFILE },
            { tostring(errno.EMFILE.code), errno.EIO },
            { math.huge, errno.EIO },
            { 1.5, errno.EIO },
        }) do
            code = case[1]
            local f, err = open('test/fopen_test.lua')
            assert.is_nil(f)
            assert.equal(err.type, case[2])
        end
    end

    function testcase.throw_error_without_io_tmpfile()
        local tmpfile = io.tmpfile

        -- test that throws an error if io.tmpfile function is not defined
        _G.io.tmpfile = nil
        package.loaded['io.fopen'] = nil
        local err = assert.throws(function()
            fopen = require('io.fopen')
        end)
        _G.io.tmpfile = tmpfile
        assert.match(err, '"io.tmpfile" function not found')
    end
end

local success = 0
local failure = 0
print(string.format('run %d testcases', #testfuncs))
for _, v in ipairs(testfuncs) do
    local ok, err = pcall(v.func)
    if ok then
        success = success + 1
        print(string.format('- %s ... ok', v.name))
    else
        failure = failure + 1
        print(string.format('- %s ... failed', v.name))
        print('', err)
    end
end
print('')
print(string.format('%d success, %d failure', success, failure))
os.exit(failure)
