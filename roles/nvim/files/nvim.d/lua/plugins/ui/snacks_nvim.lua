local function term_nav(dir)
    return function(self)
        return self:is_floating() and '<c-' .. dir .. '>' or vim.schedule(function() vim.cmd.wincmd(dir) end)
    end
end

local picker_spec = {
    name = 'snacks',
    commands = {
        files = 'files',
        live_grep = 'grep',
        oldfiles = 'recent',
        grep_cword = 'grep_word',
        grep_visual = 'grep_word',
    },
    open = function(source, opts) return Snacks.picker.pick(source, opts) end,
}

if not GlobalUtils.pick.register(picker_spec) then return {} end

local function selected_paths(picker)
    if vim.fn.mode():find('^[vV]') then picker.list:select() end

    local paths = {}
    for _, item in ipairs(picker:selected({ fallback = true })) do
        local path = Snacks.picker.util.path(item)
        if path then paths[#paths + 1] = path end
    end

    picker.list:set_selected()

    return paths
end

-- Each choice carries the transformation it names; the preview value is that
-- transformation applied to the first path.
local path_parts = {
    { label = 'Absolute path', fn = function(path) return path end },
    { label = 'Path relative to CWD', fn = function(path) return vim.fn.fnamemodify(path, ':.') end },
    { label = 'Path relative to HOME', fn = function(path) return vim.fn.fnamemodify(path, ':~') end },
    { label = 'Filename', fn = function(path) return vim.fs.basename(path) end },
    {
        label = 'Filename without extension',
        fn = function(path) return vim.fn.fnamemodify(vim.fs.basename(path), ':r') end,
    },
    {
        label = 'Extension of the filename',
        fn = function(path) return vim.fn.fnamemodify(vim.fs.basename(path), ':e') end,
    },
}

local function path_choices(path)
    return vim.tbl_map(
        function(part) return { label = part.label, fn = part.fn, value = part.fn(path) } end,
        path_parts
    )
end

local function explorer_yank_part(picker)
    local paths = selected_paths(picker)
    if #paths == 0 then
        Snacks.notify.warn('No file selected.')
        return
    end

    vim.ui.select(path_choices(paths[1]), {
        prompt = 'Choose path part to copy:',
        format_item = function(item) return string.format('%-30s %s', item.label, item.value) end,
    }, function(choice)
        if not choice then
            Snacks.notify.info('Copy cancelled.')
            return
        end

        local values = vim.tbl_map(choice.fn, paths)

        vim.fn.setreg('+', table.concat(values, '\n'), 'l')
        Snacks.notify.info('Copied to clipboard: ' .. choice.label)
    end)
end

local function toggle_cwd(picker)
    local root = vim.fs.normalize(GlobalUtils.root.get())
    local cwd = vim.fs.normalize(vim.uv.cwd() or '.')
    local current = vim.fs.normalize(picker:cwd())

    picker:set_cwd(current == root and cwd or root)
    picker:find({ refresh = true })
end

local function toggle_hidden_and_ignored(picker)
    local show = not (picker.opts.hidden and picker.opts.ignored)
    picker.opts.hidden = show
    picker.opts.ignored = show
    picker.list:set_target()
    picker:find()
end

return {
    {
        'folke/snacks.nvim',
        optional = true,
        init = function()
            local function set_git_status_highlights()
                local highlights = {
                    GitStatus = { fg = '#61afef' },
                    GitStatusAdded = { fg = '#98c379' },
                    GitStatusModified = { fg = '#e5c07b' },
                    GitStatusDeleted = { fg = '#e06c75' },
                    GitStatusRenamed = { fg = '#56b6c2' },
                    GitStatusCopied = { fg = '#56b6c2' },
                    GitStatusUntracked = { fg = '#7f848e' },
                    GitStatusIgnored = { fg = '#7f848e' },
                    GitStatusUnmerged = { fg = '#e06c75', bold = true },
                    GitStatusStaged = { fg = '#61afef' },
                }

                for name, opts in pairs(highlights) do
                    vim.api.nvim_set_hl(0, 'SnacksPicker' .. name, opts)
                end
            end

            vim.api.nvim_create_autocmd('ColorScheme', {
                group = vim.api.nvim_create_augroup('snacks_explorer_git_highlights', { clear = true }),
                callback = set_git_status_highlights,
            })
            set_git_status_highlights()

            vim.api.nvim_create_autocmd({ 'BufEnter', 'VimEnter' }, {
                group = vim.api.nvim_create_augroup('snacks_explorer_git_cache', { clear = true }),
                callback = function(event)
                    vim.schedule(function()
                        if not vim.api.nvim_buf_is_valid(event.buf) then return end

                        local ok, git = pcall(require, 'snacks.explorer.git')
                        if ok then git.update(GlobalUtils.root.get({ buf = event.buf }), { untracked = true }) end
                    end)
                end,
            })
        end,
        opts = {
            bigfile = {},
            dashboard = {
                preset = {
                    pick = function(cmd, opts) return GlobalUtils.pick(cmd, opts)() end,
                    header = [[

██╗     ███████╗████████╗███████╗     ██████╗ ███████╗████████╗     ██████╗  ██████╗ ██╗███╗   ██╗██╗
██║     ██╔════╝╚══██╔══╝██╔════╝    ██╔════╝ ██╔════╝╚══██╔══╝    ██╔════╝ ██╔═══██╗██║████╗  ██║██║
██║     █████╗     ██║   ███████╗    ██║  ███╗█████╗     ██║       ██║  ███╗██║   ██║██║██╔██╗ ██║██║
██║     ██╔══╝     ██║   ╚════██║    ██║   ██║██╔══╝     ██║       ██║   ██║██║   ██║██║██║╚██╗██║╚═╝
███████╗███████╗   ██║   ███████║    ╚██████╔╝███████╗   ██║       ╚██████╔╝╚██████╔╝██║██║ ╚████║██╗
╚══════╝╚══════╝   ╚═╝   ╚══════╝     ╚═════╝ ╚══════╝   ╚═╝        ╚═════╝  ╚═════╝ ╚═╝╚═╝  ╚═══╝╚═╝

]],
                    keys = {
                        {
                            icon = ' ',
                            key = 'f',
                            desc = 'Find File',
                            action = ":lua Snacks.dashboard.pick('files')",
                        },
                        { icon = ' ', key = 'n', desc = 'New File', action = ':ene | startinsert' },
                        {
                            icon = ' ',
                            key = 'g',
                            desc = 'Find Text',
                            action = ":lua Snacks.dashboard.pick('live_grep')",
                        },
                        {
                            icon = ' ',
                            key = 'r',
                            desc = 'Recent Files',
                            action = ":lua Snacks.dashboard.pick('oldfiles')",
                        },
                        {
                            icon = ' ',
                            key = 'c',
                            desc = 'Config',
                            action = ":lua Snacks.dashboard.pick('files', {cwd = vim.fn.stdpath('config')})",
                        },
                        { icon = ' ', key = 's', desc = 'Restore Session', section = 'session' },
                        { icon = '󰒲 ', key = 'l', desc = 'Lazy', action = ':Lazy' },
                        { icon = ' ', key = 'q', desc = 'Quit', action = ':qa' },
                    },
                },
            },
            explorer = {},
            gitbrowse = {},
            image = {},
            indent = {},
            input = {},
            notifier = {},
            picker = {
                actions = {
                    explorer_yank_part = explorer_yank_part,
                    toggle_cwd = toggle_cwd,
                    toggle_hidden_and_ignored = toggle_hidden_and_ignored,
                },
                win = {
                    input = {
                        keys = {
                            ['<a-c>'] = { 'toggle_cwd', mode = { 'n', 'i' } },
                        },
                    },
                },
                sources = {
                    explorer = {
                        icons = {
                            git = {
                                staged = '󰐖',
                                added = '󰝒',
                                modified = '󰏫',
                                deleted = '󰍵',
                                renamed = '󰳏',
                                untracked = '󰙨',
                                ignored = '󰮯',
                                unmerged = '󰞋',
                            },
                        },
                        win = {
                            list = {
                                keys = {
                                    ['<c-h>'] = 'toggle_hidden_and_ignored',
                                    ['Y'] = { 'explorer_yank_part', mode = { 'n', 'x' } },
                                },
                            },
                        },
                    },
                },
            },
            profiler = { pick = { picker = 'snacks' } },
            quickfile = {},
            scope = {},
            scroll = {},
            statuscolumn = {
                enabled = false,
                folds = {
                    open = true,
                    git_hl = true,
                },
            },
            terminal = {
                bo = { buflisted = false },
                win = {
                    keys = {
                        nav_h = { '<c-h>', term_nav('h'), desc = 'Go to Left Window', expr = true, mode = 't' },
                        nav_j = { '<c-j>', term_nav('j'), desc = 'Go to Lower Window', expr = true, mode = 't' },
                        nav_k = { '<c-k>', term_nav('k'), desc = 'Go to Upper Window', expr = true, mode = 't' },
                        nav_l = { '<c-l>', term_nav('l'), desc = 'Go to Right Window', expr = true, mode = 't' },
                    },
                },
            },
            toggle = { map = GlobalUtils.safe_keymap_set },
            words = {},
        },
        keys = {
            { '<leader>.', function() Snacks.scratch() end, desc = 'Toggle Scratch Buffer' },
            { '<leader>S', function() Snacks.scratch.select() end, desc = 'Select Scratch Buffer' },
            { '<leader>dps', function() Snacks.profiler.scratch() end, desc = 'Profiler Scratch Buffer' },
            { '<leader>,', function() Snacks.picker.buffers() end, desc = 'Switch Buffer' },
            { '<leader>/', GlobalUtils.pick('live_grep'), desc = 'Grep (Root Dir)' },
            { '<leader>:', function() Snacks.picker.command_history() end, desc = 'Command History' },
            { '<leader><space>', GlobalUtils.pick('files'), desc = 'Find Files (Root Dir)' },
            {
                '<leader>fe',
                function() Snacks.explorer({ cwd = GlobalUtils.root.get() }) end,
                desc = 'Explorer Snacks (Root Dir)',
            },
            {
                '<leader>fE',
                function() Snacks.explorer() end,
                desc = 'Explorer Snacks (cwd)',
            },
            { '<leader>e', '<leader>fe', desc = 'Explorer Snacks (Root Dir)', remap = true },
            { '<leader>E', '<leader>fE', desc = 'Explorer Snacks (cwd)', remap = true },
            { '<leader>fb', function() Snacks.picker.buffers() end, desc = 'Buffers' },
            { '<leader>be', function() Snacks.picker.buffers() end, desc = 'Buffers' },
            {
                '<leader>fB',
                function() Snacks.picker.buffers({ hidden = true, nofile = true }) end,
                desc = 'Buffers (all)',
            },
            { '<leader>fc', GlobalUtils.pick.config_files(), desc = 'Find Config File' },
            { '<leader>ff', GlobalUtils.pick('files'), desc = 'Find Files (Root Dir)' },
            { '<leader>fF', GlobalUtils.pick('files', { root = false }), desc = 'Find Files (cwd)' },
            { '<leader>fg', function() Snacks.picker.git_files() end, desc = 'Find Files (git-files)' },
            { '<leader>fr', GlobalUtils.pick('oldfiles'), desc = 'Recent' },
            { '<leader>fR', function() Snacks.picker.recent({ filter = { cwd = true } }) end, desc = 'Recent (cwd)' },
            { '<leader>gc', function() Snacks.picker.git_log() end, desc = 'Commits' },
            {
                '<leader>n',
                function()
                    if Snacks.config.picker and Snacks.config.picker.enabled then
                        Snacks.picker.notifications()
                    else
                        Snacks.notifier.show_history()
                    end
                end,
                desc = 'Notification History',
            },
            { '<leader>un', function() Snacks.notifier.hide() end, desc = 'Dismiss All Notifications' },
            { '<leader>gb', function() Snacks.picker.git_branches() end, desc = 'Git Branches' },
            { '<leader>gB', function() Snacks.gitbrowse() end, desc = 'Git Browse (open)', mode = { 'n', 'x' } },
            { '<leader>gl', function() Snacks.picker.git_log() end, desc = 'Git Log' },
            { '<leader>gL', function() Snacks.picker.git_log_line() end, desc = 'Git Log Line' },
            { '<leader>gs', function() Snacks.picker.git_status() end, desc = 'Git Status' },
            { '<leader>ge', function() Snacks.picker.git_status() end, desc = 'Git Status' },
            { '<leader>gS', function() Snacks.picker.git_stash() end, desc = 'Git Stash' },
            { '<leader>gd', function() Snacks.picker.git_diff() end, desc = 'Git Diff (Hunks)' },
            {
                '<leader>gD',
                function() Snacks.picker.git_diff({ base = 'origin', group = true }) end,
                desc = 'Git Diff (Origin)',
            },
            { '<leader>gf', function() Snacks.picker.git_log_file() end, desc = 'Git Log File' },
            { '<leader>s"', function() Snacks.picker.registers() end, desc = 'Registers' },
            { '<leader>s/', function() Snacks.picker.search_history() end, desc = 'Search History' },
            { '<leader>sa', function() Snacks.picker.autocmds() end, desc = 'Autocmds' },
            { '<leader>sb', function() Snacks.picker.lines() end, desc = 'Buffer Lines' },
            { '<leader>sB', function() Snacks.picker.grep_buffers() end, desc = 'Grep Open Buffers' },
            { '<leader>sc', function() Snacks.picker.command_history() end, desc = 'Command History' },
            { '<leader>sC', function() Snacks.picker.commands() end, desc = 'Commands' },
            { '<leader>sd', function() Snacks.picker.diagnostics_buffer() end, desc = 'Buffer Diagnostics' },
            { '<leader>sD', function() Snacks.picker.diagnostics() end, desc = 'Diagnostics' },
            { '<leader>sg', GlobalUtils.pick('live_grep'), desc = 'Grep (Root Dir)' },
            { '<leader>sG', GlobalUtils.pick('live_grep', { root = false }), desc = 'Grep (cwd)' },
            { '<leader>sh', function() Snacks.picker.help() end, desc = 'Help Pages' },
            { '<leader>sH', function() Snacks.picker.highlights() end, desc = 'Highlights' },
            { '<leader>sj', function() Snacks.picker.jumps() end, desc = 'Jumps' },
            { '<leader>sk', function() Snacks.picker.keymaps() end, desc = 'Keymaps' },
            { '<leader>sl', function() Snacks.picker.loclist() end, desc = 'Location List' },
            { '<leader>sM', function() Snacks.picker.man() end, desc = 'Man Pages' },
            { '<leader>sm', function() Snacks.picker.marks() end, desc = 'Marks' },
            { '<leader>sR', function() Snacks.picker.resume() end, desc = 'Resume' },
            { '<leader>sq', function() Snacks.picker.qflist() end, desc = 'Quickfix List' },
            {
                '<leader>sw',
                GlobalUtils.pick('grep_cword'),
                desc = 'Word or Selection (Root Dir)',
                mode = { 'n', 'x' },
            },
            {
                '<leader>sW',
                GlobalUtils.pick('grep_cword', { root = false }),
                desc = 'Word or Selection (cwd)',
                mode = { 'n', 'x' },
            },
            { '<leader>uC', function() Snacks.picker.colorschemes() end, desc = 'Colorschemes' },
            {
                '<leader>ss',
                function() Snacks.picker.lsp_symbols({ filter = GlobalUtils.kind_filter }) end,
                desc = 'Goto Symbol',
            },
            {
                '<leader>sS',
                function() Snacks.picker.lsp_workspace_symbols({ filter = GlobalUtils.kind_filter }) end,
                desc = 'Goto Symbol (Workspace)',
            },
        },
    },
    {
        'neovim/nvim-lspconfig',
        optional = true,
        opts = function()
            local Keys = require('plugins.lsp.keymaps').get()

            vim.list_extend(Keys, {
                {
                    'gd',
                    function() Snacks.picker.lsp_definitions() end,
                    desc = 'Goto Definition',
                    has = 'definition',
                },
                {
                    'gr',
                    function() Snacks.picker.lsp_references() end,
                    desc = 'References',
                    nowait = true,
                },
                {
                    'gI',
                    function() Snacks.picker.lsp_implementations() end,
                    desc = 'Goto Implementation',
                },
                {
                    'gy',
                    function() Snacks.picker.lsp_type_definitions() end,
                    desc = 'Goto T[y]pe Definition',
                },
            })
        end,
    },
}
