local M = {}

local installed = {}
local queries = {}

local function lang_for(what) return vim.treesitter.language.get_lang(what or vim.bo.filetype) end

function M.get_installed(refresh)
    if refresh or vim.tbl_isempty(installed) then
        installed = {}
        queries = {}

        local ok, ts = pcall(require, 'nvim-treesitter')
        if ok and ts.get_installed then
            for _, lang in ipairs(ts.get_installed('parsers')) do
                installed[lang] = true
            end
        end
    end

    return installed
end

function M.have(what, query)
    local lang = lang_for(what)
    if not lang then return false end
    if not M.get_installed()[lang] then return false end
    if not query then return true end

    local key = lang .. ':' .. query
    if queries[key] == nil then queries[key] = vim.treesitter.query.get(lang, query) ~= nil end

    return queries[key]
end

function M.foldexpr() return M.have(nil, 'folds') and vim.treesitter.foldexpr() or '0' end

function M.indentexpr() return M.have(nil, 'indents') and require('nvim-treesitter').indentexpr() or -1 end

function M.build(fn)
    local ok, err = pcall(fn)
    if not ok then GlobalUtils.warn(err, { title = 'nvim-treesitter' }) end
end

return M
