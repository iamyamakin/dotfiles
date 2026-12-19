local function color(group, prop)
    prop = prop or 'fg'
    local hl = vim.api.nvim_get_hl(0, { name = group, link = false })

    return hl[prop] and string.format('#%06x', hl[prop])
end

local function dedup(list)
    local ret = {}
    local seen = {}

    for _, v in ipairs(list) do
        if not seen[v] then
            table.insert(ret, v)
            seen[v] = true
        end
    end
    return ret
end

local function get_plugin(name) return require('lazy.core.config').spec.plugins[name] end

local function is_loaded(name)
    return require('lazy.core.config').plugins[name] and require('lazy.core.config').plugins[name]._.loaded
end

local cache = {}

local function memoize(fn)
    return function(...)
        local key = vim.inspect({ ... })

        cache[fn] = cache[fn] or {}
        if cache[fn][key] == nil then cache[fn][key] = fn(...) end

        return cache[fn][key]
    end
end

local function on_very_lazy(fn)
    vim.api.nvim_create_autocmd('User', {
        pattern = 'VeryLazy',
        callback = function() fn() end,
    })
end

local function opts(name)
    local plugin = get_plugin(name)

    if not plugin then return {} end

    return require('lazy.core.plugin').values(plugin, 'opts', false)
end

local function safe_keymap_set(mode, lhs, rhs, new_opts)
    local keys = require('lazy.core.handler').handlers.keys
    local modes = type(mode) == 'string' and { mode } or mode

    modes = vim.tbl_filter(function(m) return not (keys.have and keys:have(lhs, m)) end, modes)

    if #modes > 0 then
        new_opts = new_opts or {}
        new_opts.silent = new_opts.silent ~= false
        if new_opts.remap and not vim.g.vscode then new_opts.remap = nil end
        -- Snacks is loaded eagerly (lazy = false, priority = 1000), but this helper is
        -- exported globally, so guard against a caller running before that — e.g. from a
        -- plugin spec's init(), which runs at spec-collection time.
        local set = Snacks and Snacks.keymap and Snacks.keymap.set or vim.keymap.set

        set(modes, lhs, rhs, new_opts)
    end
end

local function statuscolumn()
    if not package.loaded.snacks then return '' end

    local ok, ret = pcall(require('snacks.statuscolumn').get)

    return ok and ret or ''
end

-- Switch the current window to expression folding unless the user already chose a fold
-- method or expression; a second provider therefore never overrides the first.
local function use_foldexpr(expr)
    if vim.wo.foldmethod == vim.api.nvim_get_option_info2('foldmethod', {}).default then vim.wo.foldmethod = 'expr' end
    if vim.wo.foldexpr == vim.api.nvim_get_option_info2('foldexpr', {}).default then vim.wo.foldexpr = expr end
end

return setmetatable({
    uri = vim.uri,
    color = color,
    dedup = dedup,
    get_plugin = get_plugin,
    is_loaded = is_loaded,
    memoize = memoize,
    on_very_lazy = on_very_lazy,
    opts = opts,
    safe_keymap_set = safe_keymap_set,
    statuscolumn = statuscolumn,
    use_foldexpr = use_foldexpr,
}, {
    __index = function(t, k)
        local modname = 'utils.' .. k
        local ok, mod = pcall(require, modname)
        if ok then
            t[k] = mod
            return mod
        end
        if not tostring(mod):find("module '" .. modname .. "' not found", 1, true) then error(mod) end

        local lazy_util = require('lazy.core.util')
        if lazy_util[k] then return lazy_util[k] end

        error(mod)
    end,
})
