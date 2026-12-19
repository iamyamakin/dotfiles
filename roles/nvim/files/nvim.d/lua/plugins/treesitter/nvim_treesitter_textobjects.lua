return {
    'nvim-treesitter/nvim-treesitter-textobjects',
    branch = 'main',
    event = 'VeryLazy',
    opts = {
        move = {
            enable = true,
            set_jumps = true,
            keys = {
                goto_next_start = {
                    [']f'] = '@function.outer',
                    [']c'] = '@class.outer',
                    [']a'] = '@parameter.inner',
                },
                goto_next_end = {
                    [']F'] = '@function.outer',
                    [']C'] = '@class.outer',
                    [']A'] = '@parameter.inner',
                },
                goto_previous_start = {
                    ['[f'] = '@function.outer',
                    ['[c'] = '@class.outer',
                    ['[a'] = '@parameter.inner',
                },
                goto_previous_end = {
                    ['[F'] = '@function.outer',
                    ['[C'] = '@class.outer',
                    ['[A'] = '@parameter.inner',
                },
            },
        },
    },
    config = function(_, opts)
        local textobjects = require('nvim-treesitter-textobjects')
        if not textobjects.setup then
            GlobalUtils.error('Please run `:Lazy update nvim-treesitter-textobjects` to use the main branch.')
            return
        end

        textobjects.setup(opts)

        local function attach(buf)
            local filetype = vim.bo[buf].filetype
            if not (vim.tbl_get(opts, 'move', 'enable') and GlobalUtils.treesitter.have(filetype, 'textobjects')) then
                return
            end

            local moves = vim.tbl_get(opts, 'move', 'keys') or {}

            for method, keymaps in pairs(moves) do
                for key, query in pairs(keymaps) do
                    local queries = type(query) == 'table' and query or { query }
                    local parts = {}
                    for _, q in ipairs(queries) do
                        local part = q:gsub('@', ''):gsub('%..*', '')
                        table.insert(parts, part:sub(1, 1):upper() .. part:sub(2))
                    end
                    local desc = table.concat(parts, ' or ')
                    desc = (key:sub(1, 1) == '[' and 'Prev ' or 'Next ') .. desc
                    desc = desc .. (key:sub(2, 2) == key:sub(2, 2):upper() and ' End' or ' Start')

                    vim.keymap.set({ 'n', 'x', 'o' }, key, function()
                        if vim.wo.diff and key:find('[cC]') then return vim.cmd('normal! ' .. key) end
                        require('nvim-treesitter-textobjects.move')[method](query, 'textobjects')
                    end, {
                        buffer = buf,
                        desc = desc,
                        silent = true,
                    })
                end
            end
        end

        vim.api.nvim_create_autocmd('FileType', {
            group = vim.api.nvim_create_augroup('globalutils_treesitter_textobjects', { clear = true }),
            callback = function(event) attach(event.buf) end,
        })

        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
            if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype ~= '' then attach(buf) end
        end
    end,
}
