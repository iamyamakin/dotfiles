-- Run from the repository root: nvim --headless -u NONE -l scripts/test-nvim-root.lua
local config = vim.fn.getcwd() .. '/roles/nvim/files/nvim.d'
GlobalUtils = {
    norm = vim.fs.normalize,
    lsp = { get_clients = function() return {} end },
    pick = setmetatable({
        register = function() return true end,
        config_files = function()
            return function() end
        end,
    }, {
        __call = function()
            return function() end
        end,
    }),
}
local root = dofile(config .. '/lua/utils/root.lua')
GlobalUtils.root = root
root.setup()

local temp = vim.fn.tempname()
vim.fn.mkdir(temp .. '/project/.git', 'p')
vim.fn.mkdir(temp .. '/outside', 'p')
vim.cmd.cd(temp .. '/outside')
local cwd = root.cwd()
local project = root.realpath(temp .. '/project')
local function buffer(name)
    local buf = vim.api.nvim_create_buf(true, false)
    if name then vim.api.nvim_buf_set_name(buf, name) end
    return buf
end
local function equal(expected, actual) assert(vim.deep_equal(expected, actual), vim.inspect(actual)) end

local first = buffer(temp .. '/project/first.tsx')
vim.api.nvim_set_current_buf(first)
equal(project, root.get())
equal(project, root.get({ buf = 0 }))
local unnamed = buffer()
vim.api.nvim_set_current_buf(unnamed)
equal(cwd, root.get({ buf = 0 }))
assert(root.cache[0] == nil, 'buffer zero must use the real buffer cache key')
vim.api.nvim_set_current_buf(first)
local cached = buffer(temp .. '/project/cached.tsx')
equal(project, root.get({ buf = cached }))
vim.api.nvim_buf_delete(cached, { force = true })
assert(root.cache[cached] == nil, 'wipeout must clear the cached root')
root.cache[cached] = project
equal(cwd, root.get({ buf = cached }))
root.cache[cached] = nil
equal(nil, root.bufpath(cached))
equal({}, root.detect({ buf = cached, spec = { function() error('invalid buffer reached detector') end } }))

vim.fn.mkdir(temp .. '/project-tools', 'p')
local sibling = buffer(temp .. '/project-tools/file.lua')
GlobalUtils.lsp.get_clients = function() return { { name = 'example', config = {}, root_dir = project } } end
equal({ project }, root.detectors.lsp(first))
equal({}, root.detectors.lsp(sibling))
GlobalUtils.lsp.get_clients = function() return {} end

local updates = {}
package.preload['snacks.explorer.git'] = function()
    return {
        update = function(path, opts) updates[#updates + 1] = { path = path, untracked = opts.untracked } end,
    }
end
local specs = dofile(config .. '/lua/plugins/ui/snacks_nvim.lua')
specs[1].init()
local function enter(buf)
    vim.api.nvim_exec_autocmds('BufEnter', {
        buf = buf,
        group = 'snacks_explorer_git_cache',
    })
end
-- Execute the exact scheduled callback after its event buffer has been wiped.
local deleted = buffer(temp .. '/project/deleted.tsx')
enter(deleted)
vim.api.nvim_buf_delete(deleted, { force = true })
vim.wait(50, function() return false end)
equal({}, updates)
enter(first)
assert(vim.wait(1000, function() return #updates > 0 end), 'live buffer update did not run')
equal({ { path = project, untracked = true } }, updates)

vim.cmd.cd(config)
vim.fn.delete(temp, 'rf')
print('PASS: root detection, buffer zero, wipeout cache, and scheduled Snacks updates')
