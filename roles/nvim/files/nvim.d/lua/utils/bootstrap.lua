-- Fail-closed lazy.nvim bootstrap (SEC-004). Ensure the lazy.nvim checkout is exactly the
-- commit pinned in the lockfile and is pristine before any lazy.nvim code can run. There is
-- no fallback to a moving branch. On any failure print a clear error and exit; never reset or
-- clean automatically, because that could destroy local changes.
local M = {}

local function fail(msg)
    if #vim.api.nvim_list_uis() == 0 then
        io.stderr:write(msg .. '\n')
        os.exit(1)
    end
    vim.api.nvim_echo({ { msg, 'ErrorMsg' }, { '\nPress any key to exit...' } }, true, {})
    vim.fn.getchar()
    os.exit(1)
end

local function git(args)
    local out = vim.fn.system(args)
    return vim.v.shell_error == 0, out
end

function M.ensure()
    local lazypath = vim.fn.stdpath('data') .. '/lazy/lazy.nvim'

    local lockpath = vim.fn.stdpath('config') .. '/lazy-lock.json'
    local lockhandle = io.open(lockpath, 'r')
    if not lockhandle then fail('lazy.nvim bootstrap: missing lockfile ' .. lockpath) end
    local lockjson = lockhandle:read('*a')
    lockhandle:close()
    local decoded, lock = pcall(vim.json.decode, lockjson)
    if not decoded or type(lock) ~= 'table' or type(lock['lazy.nvim']) ~= 'table' then
        fail('lazy.nvim bootstrap: invalid lockfile or missing lazy.nvim entry')
    end
    local pin = lock['lazy.nvim'].commit
    -- Lua patterns have no {n} quantifier: check the length separately from the character class.
    if type(pin) ~= 'string' or #pin ~= 40 or not pin:match('^[0-9a-f]+$') then
        fail('lazy.nvim bootstrap: lazy.nvim lockfile commit must be a full 40-hex SHA')
    end

    if not vim.uv.fs_stat(lazypath) then
        local cloned, out =
            git({ 'git', 'clone', '--filter=blob:none', 'https://github.com/folke/lazy.nvim.git', lazypath })
        if not cloned then fail('lazy.nvim bootstrap: clone failed:\n' .. out) end
    end

    -- A partial or corrupted checkout is not a usable git repo: fail closed rather than run it.
    local head_ok, head = git({ 'git', '-C', lazypath, 'rev-parse', 'HEAD' })
    if not head_ok then fail('lazy.nvim bootstrap: invalid checkout at ' .. lazypath .. '; remove it and retry') end
    if head:gsub('%s+', '') ~= pin then
        if not git({ 'git', '-C', lazypath, 'cat-file', '-e', pin .. '^{commit}' }) then
            local fetched, fout = git({ 'git', '-C', lazypath, 'fetch', 'origin', pin })
            if not fetched then fail('lazy.nvim bootstrap: cannot fetch pinned commit ' .. pin .. ':\n' .. fout) end
        end
        local checked, cout = git({ 'git', '-C', lazypath, 'checkout', '--detach', pin })
        if not checked then fail('lazy.nvim bootstrap: cannot checkout pinned commit:\n' .. cout) end
        local verified, vhead = git({ 'git', '-C', lazypath, 'rev-parse', 'HEAD' })
        if not verified or vhead:gsub('%s+', '') ~= pin then
            fail('lazy.nvim bootstrap: checkout does not match the pinned commit')
        end
    end

    -- Matching HEAD is not enough: the worktree must be pristine. Refuse to run if any tracked
    -- file is modified or any untracked file (e.g. an executable) was added. A clean checkout is
    -- the normal state, so this does not interfere with the lockfile-driven update workflow.
    local status_ok, status = git({ 'git', '-C', lazypath, 'status', '--porcelain' })
    if not status_ok or status:gsub('%s+', '') ~= '' then
        fail('lazy.nvim bootstrap: checkout at ' .. lazypath .. ' is modified; refusing to run lazy.nvim')
    end

    return lazypath
end

return M
