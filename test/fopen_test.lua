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

    -- test that return error if io.tmpfile function returns error
    _G.io.tmpfile = function()
        errno_set(errno.EMFILE.code)
        return nil, 'failed'
    end
    package.loaded['io.fopen'] = nil
    fopen = require('io.fopen')
    local f, err = fopen(1)
    _G.io.tmpfile = tmpfile
    assert.is_nil(f)
    assert.equal(err.type, errno.EMFILE)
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
