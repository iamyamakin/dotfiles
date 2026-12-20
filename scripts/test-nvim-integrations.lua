-- Run: nvim --headless -u NONE -l scripts/test-nvim-integrations.lua
local config = vim.env.DOTFILES_NVIM_CONFIG or vim.fn.getcwd() .. '/roles/nvim/files/nvim.d'
local function load(path) return dofile(config .. '/lua/' .. path .. '.lua') end
local function equal(expected, actual) assert(vim.deep_equal(expected, actual), vim.inspect(actual)) end
local failures = {}
local function test(name, fn)
    local ok, err = xpcall(fn, debug.traceback)
    if ok then
        print('PASS: ' .. name)
    else
        failures[#failures + 1] = name .. ': ' .. err
        print('FAIL: ' .. failures[#failures])
    end
end
local lspconfig = vim.fn.stdpath('data') .. '/lazy/nvim-lspconfig'
assert(vim.uv.fs_stat(lspconfig .. '/lsp/biome.lua'), 'Install the locked nvim-lspconfig plugin first')
vim.opt.rtp:prepend(lspconfig)
GlobalUtils = { warn = function() end }
local lsp = load('utils/lsp')
GlobalUtils.lsp = lsp

test('Biome uses native root detection for configured workspaces only', function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir .. '/configured/src', 'p')
    vim.fn.mkdir(dir .. '/plain/src', 'p')
    vim.fn.writefile({ '{}' }, dir .. '/configured/biome.json')
    vim.fn.writefile({ '{}' }, dir .. '/configured/package-lock.json')
    local configured = vim.api.nvim_create_buf(true, false)
    local plain = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(configured, dir .. '/configured/src/file.ts')
    vim.api.nvim_buf_set_name(plain, dir .. '/plain/src/file.ts')
    local opts = load('plugins/formatting/biome')[2].opts.servers.biome
    local native = dofile(lspconfig .. '/lsp/biome.lua')
    local effective = vim.tbl_deep_extend('force', native, opts)
    local roots = {}
    effective.root_dir(configured, function(root) roots[#roots + 1] = root end)
    effective.root_dir(plain, function(root) roots[#roots + 1] = root end)
    equal({ vim.uv.fs_realpath(dir .. '/configured') }, roots)
    vim.fn.delete(dir, 'rf')
end)

test('LSP commands select one client and preserve command context', function()
    local get_clients, buf_request = vim.lsp.get_clients, vim.lsp.buf_request
    local warnings, calls = {}, {}
    local clients = {
        { name = 'eslint', id = 1 },
        { name = 'vtsls', id = 2 },
        { name = 'vtsls', id = 3 },
    }
    local buf = vim.api.nvim_get_current_buf()
    local handler = function() end
    for _, client in ipairs(clients) do
        function client:exec_cmd(command, context, callback)
            calls[#calls + 1] = { client = self.id, command = command, context = context, handler = callback }
            return 'executed'
        end
    end
    vim.lsp.get_clients = function(filter)
        equal(buf, filter.bufnr)
        return vim.tbl_filter(
            function(client)
                return (not filter.name or client.name == filter.name) and (not filter.id or client.id == filter.id)
            end,
            clients
        )
    end
    vim.lsp.buf_request = function() error('command was broadcast') end
    GlobalUtils.warn = function(message) warnings[#warnings + 1] = message end
    local ok, err = xpcall(function()
        equal(
            'executed',
            lsp.execute({
                command = 'typescript.selectTypeScriptVersion',
                arguments = { 'workspace' },
                title = 'Choose version',
                filter = 'vtsls',
                handler = handler,
            })
        )
        equal(1, #calls)
        equal(2, calls[1].client)
        equal({ bufnr = buf }, calls[1].context)
        equal(handler, calls[1].handler)
        equal({
            command = 'typescript.selectTypeScriptVersion',
            arguments = { 'workspace' },
            title = 'Choose version',
        }, calls[1].command)
        lsp.execute({ command = 'test', filter = { id = 3 } })
        equal(3, calls[2].client)
        lsp.execute({ command = 'test', filter = 'missing' })
        equal(2, #calls)
        equal(1, #warnings)
    end, debug.traceback)
    vim.lsp.get_clients, vim.lsp.buf_request = get_clients, buf_request
    assert(ok, err)
end)

test('capability callbacks rerun after detach and stay independent per buffer', function()
    local first, second = vim.api.nvim_create_buf(true, false), vim.api.nvim_create_buf(true, false)
    local client = { id = 9191, attached_buffers = { [first] = true, [second] = true } }
    function client:supports_method(_, buf)
        equal(9191, self.id)
        assert(type(buf) == 'number', 'supports_method requires a buffer number')
        return true
    end
    local get_client = vim.lsp.get_client_by_id
    vim.lsp.get_client_by_id = function() return client end
    local calls = { [first] = 0, [second] = 0 }
    lsp.on_supports_method('textDocument/inlayHint', function(_, buf) calls[buf] = calls[buf] + 1 end)
    lsp.setup()
    local function event(name, buf)
        vim.api.nvim_exec_autocmds(name, {
            buf = buf,
            data = { client_id = client.id },
        })
    end
    local ok, err = xpcall(function()
        event('LspAttach', first)
        event('LspAttach', second)
        event('LspAttach', first)
        equal({ [first] = 1, [second] = 1 }, calls)
        event('LspDetach', first)
        event('LspAttach', first)
        event('LspAttach', second)
        equal({ [first] = 2, [second] = 1 }, calls)
    end, debug.traceback)
    vim.lsp.get_client_by_id = get_client
    assert(ok, err)
end)

test('Treesitter refresh invalidates both positive and negative query results', function()
    local original_ts, query_get = package.loaded['nvim-treesitter'], vim.treesitter.query.get
    local available = false
    package.loaded['nvim-treesitter'] = { get_installed = function() return { 'lua' } end }
    vim.treesitter.query.get = function() return available and {} or nil end
    local ok, err = xpcall(function()
        local ts = load('utils/treesitter')
        equal(false, ts.have('lua', 'highlights'))
        available = true
        ts.get_installed(true)
        equal(true, ts.have('lua', 'highlights'))
        available = false
        ts.get_installed(true)
        equal(false, ts.have('lua', 'highlights'))
    end, debug.traceback)
    package.loaded['nvim-treesitter'], vim.treesitter.query.get = original_ts, query_get
    assert(ok, err)
end)

test('linter prepended arguments remain before stdin arguments in order', function()
    local original = package.loaded.lint
    local fake = { linters = { test = { args = { '--stdin', '-' } } } }
    package.loaded.lint = fake
    load('plugins/linting/nvim_lint').config(nil, {
        linters = { test = { prepend_args = { '--config', 'custom' } } },
        linters_by_ft = {},
        events = { 'User' },
    })
    package.loaded.lint = original
    equal({ '--config', 'custom', '--stdin', '-' }, fake.linters.test.args)
end)

test('TypeScript keeps vtsls and Node debugging without Deno setup', function()
    local specs = load('plugins/langs/typescript')
    local servers = specs[2].opts.servers
    equal(nil, servers.denols)
    equal(true, servers.vtsls.enabled)
    equal(nil, servers.vtsls.root_dir)
    local original_dap, original_utils = package.loaded.dap, package.loaded['dap.utils']
    local original_vscode = package.loaded['dap.ext.vscode']
    local dap = { adapters = {}, configurations = {} }
    package.loaded.dap, package.loaded['dap.utils'] = dap, { pick_process = function() end }
    package.loaded['dap.ext.vscode'] = { type_to_filetypes = {} }
    for _, spec in ipairs(specs) do
        if spec[1] == 'mfussenegger/nvim-dap' then spec.opts() end
    end
    package.loaded.dap, package.loaded['dap.utils'] = original_dap, original_utils
    package.loaded['dap.ext.vscode'] = original_vscode
    for _, configs in pairs(dap.configurations) do
        equal(2, #configs)
        equal('Launch Node.js file', configs[1].name)
        equal('Attach to Node.js', configs[2].name)
    end
    assert(not vim.tbl_isempty(dap.configurations), 'Node debug configuration missing')
end)

test('TypeScript selector maps deprecated tsgo to tsc', function()
    local original = vim.g.lazyvim_ts_lsp
    vim.g.lazyvim_ts_lsp = 'tsgo'
    local servers = load('plugins/langs/typescript')[2].opts.servers
    equal('tsc', vim.g.lazyvim_ts_lsp)
    equal(true, servers.tsc.enabled)
    equal(false, servers.tsgo.enabled)
    equal(false, servers.vtsls.enabled)
    vim.g.lazyvim_ts_lsp = 'tsc'
    servers = load('plugins/langs/typescript')[2].opts.servers
    equal(true, servers.tsc.enabled)
    equal(false, servers.vtsls.enabled)
    vim.g.lazyvim_ts_lsp = original
end)

test('LSP server overrides accept false, true, settings, and enabled=false', function()
    local utils, old_config, old_enable = GlobalUtils, vim.lsp.config, vim.lsp.enable
    local mason, blink = package.loaded['mason-lspconfig'], package.loaded['blink.cmp']
    local keymaps = package.loaded['plugins.lsp.keymaps']
    local configs, enabled, mason_opts = {}, {}, nil
    local noop = function() end
    local ok, err = xpcall(function()
        GlobalUtils = {
            icons = { diagnostics = {} },
            format = { register = noop },
            lsp = {
                formatter = noop,
                on_attach = noop,
                setup = noop,
                on_dynamic_capability = noop,
            },
            opts = function() return {} end,
            dedup = function(value) return value end,
        }
        package.loaded['blink.cmp'] = { get_lsp_capabilities = function() return {} end }
        package.loaded['plugins.lsp.keymaps'] = { on_attach = noop }
        package.loaded['mason-lspconfig'] = {
            get_mappings = function()
                return {
                    lspconfig_to_package = {
                        disabled = 'disabled',
                        default = 'default',
                        custom = 'custom',
                        off = 'off',
                        manual = 'manual',
                    },
                }
            end,
            setup = function(value) mason_opts = value end,
        }
        vim.lsp.config = function(name, opts) configs[name] = opts end
        vim.lsp.enable = function(name) enabled[#enabled + 1] = name end
        local spec = load('plugins/lsp/nvim_lspconfig')
        local opts = vim.deepcopy(spec.opts)
        opts.inlay_hints.enabled, opts.folds.enabled = false, false
        opts.servers = {
            disabled = false,
            default = true,
            custom = { settings = { example = true } },
            off = { enabled = false },
            manual = { mason = false },
        }
        spec.config(nil, opts)
        equal(nil, configs.disabled)
        equal(nil, configs.off)
        assert(configs.default.capabilities, 'true must configure default capabilities')
        equal({ example = true }, configs.custom.settings)
        table.sort(mason_opts.automatic_enable.exclude)
        table.sort(mason_opts.ensure_installed)
        equal({ 'disabled', 'off' }, mason_opts.automatic_enable.exclude)
        equal({ 'custom', 'default' }, mason_opts.ensure_installed)
        equal({ 'manual' }, enabled)
    end, debug.traceback)
    GlobalUtils, vim.lsp.config, vim.lsp.enable = utils, old_config, old_enable
    package.loaded['mason-lspconfig'], package.loaded['blink.cmp'] = mason, blink
    package.loaded['plugins.lsp.keymaps'] = keymaps
    pcall(vim.api.nvim_del_user_command, 'LspClientToggle')
    assert(ok, err)
end)

test('SSH ordinary yank and paste use an explicit OSC52 provider', function()
    local ssh, clipboard, option = vim.env.SSH_CONNECTION, vim.g.clipboard, vim.o.clipboard
    local osc52 = package.loaded['vim.ui.clipboard.osc52']
    local copies, pastes, contents = 0, 0, nil
    local ok, err = xpcall(function()
        vim.env.SSH_CONNECTION, vim.g.clipboard = 'test ssh session', nil
        load('configs/options')
        equal('osc52', vim.g.clipboard)
        equal('unnamedplus', vim.o.clipboard)
        equal(true, vim.o.autowrite)
        -- Replace terminal I/O, exercising the real provider and normal-mode keys.
        package.loaded['vim.ui.clipboard.osc52'] = {
            copy = function(reg)
                return function(lines, regtype)
                    equal('+', reg)
                    copies = copies + 1
                    contents = { vim.deepcopy(lines), regtype }
                end
            end,
            paste = function(reg)
                return function()
                    equal('+', reg)
                    pastes = pastes + 1
                    return contents
                end
            end,
        }
        vim.fn['provider#clipboard#Executable']()
        vim.cmd.enew()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'copied over ssh' })
        vim.cmd('normal! yy')
        vim.cmd('normal! p')
        assert(copies > 0 and pastes > 0, 'ordinary keys must reach the clipboard provider')
        equal({ 'copied over ssh', 'copied over ssh' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
        vim.g.clipboard = { name = 'user provider' }
        load('configs/options')
        equal({ name = 'user provider' }, vim.g.clipboard)
    end, debug.traceback)
    vim.env.SSH_CONNECTION, vim.g.clipboard, vim.o.clipboard = ssh, clipboard, option
    package.loaded['vim.ui.clipboard.osc52'] = osc52
    vim.cmd('bwipeout!')
    assert(ok, err)
end)

test('explorer copies multiple paths separated by a real newline', function()
    local snacks, utils, select, setreg = Snacks, GlobalUtils, vim.ui.select, vim.fn.setreg
    local copied
    local ok, err = xpcall(function()
        GlobalUtils = {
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
        Snacks = {
            picker = { util = { path = function(item) return item.file end } },
            notify = { info = function() end },
        }
        vim.ui.select = function(choices, _, callback)
            equal('Absolute path', choices[1].label)
            equal('/tmp/a.lua', choices[1].value)
            callback(choices[1])
        end
        vim.fn.setreg = function(reg, value, regtype)
            equal('+', reg)
            equal('l', regtype)
            copied = value
        end
        local spec = load('plugins/ui/snacks_nvim')[1]
        spec.opts.picker.actions.explorer_yank_part({
            selected = function() return { { file = '/tmp/a.lua' }, { file = '/tmp/b.lua' } } end,
            list = { set_selected = function() end },
        })
        equal('/tmp/a.lua\n/tmp/b.lua', copied)
        equal({ '/tmp/a.lua', '/tmp/b.lua' }, vim.split(copied, '\n', { plain = true }))
    end, debug.traceback)
    Snacks, GlobalUtils, vim.ui.select, vim.fn.setreg = snacks, utils, select, setreg
    assert(ok, err)
end)

test('Flash preserves native substitute keys', function()
    local spec = load('plugins/editor/flash_nvim')
    local flash_keys = {}
    for _, key in ipairs(spec.keys) do
        assert(key[1] ~= 's' and key[1] ~= 'S', 'native substitute key overridden')
        flash_keys[key[1]] = true
    end
    assert(flash_keys['<leader>j'] and flash_keys['<leader>J'])
end)

test('terminal height restoration targets the opened terminal across tabs', function()
    local snacks, utils = Snacks, GlobalUtils
    -- 0.13 evaluates statuscolumn on resize; earlier tests leave a v:lua expression
    -- pointing at a GlobalUtils stub without that function.
    local statuscolumn = vim.o.statuscolumn
    vim.o.statuscolumn = ''
    local toggle = setmetatable({}, {
        __index = function()
            return function()
                return { map = function() end }
            end
        end,
    })
    local first, opened
    local ok, err = xpcall(function()
        vim.o.lines = 60
        vim.cmd.tabnew()
        vim.cmd.split()
        first = vim.api.nvim_get_current_win()
        local oldbuf = vim.api.nvim_create_buf(false, true)
        vim.api.nvim_win_set_buf(first, oldbuf)
        vim.api.nvim_open_term(oldbuf, {})
        vim.api.nvim_win_resize(first, -1, 10)
        local height = vim.api.nvim_win_get_height(first)
        vim.cmd.tabnew()
        GlobalUtils = { root = { get = vim.fn.getcwd }, format = { snacks_toggle = toggle.option } }
        Snacks = {
            toggle = toggle,
            terminal = function()
                vim.cmd.split()
                opened = vim.api.nvim_get_current_win()
                local buf = vim.api.nvim_create_buf(false, true)
                vim.api.nvim_win_set_buf(opened, buf)
                vim.api.nvim_open_term(buf, {})
                return { win = opened }
            end,
        }
        local tmux = vim.env.TMUX
        vim.env.TMUX = 'test'
        vim.keymap.set('n', '<C-h>', '<cmd>NvimTmuxNavigateLeft<cr>')
        load('configs/keymaps')
        equal('<Cmd>NvimTmuxNavigateLeft<CR>', vim.fn.maparg('<C-h>', 'n'))
        vim.env.TMUX = nil
        load('configs/keymaps')
        equal('<C-W>h', vim.fn.maparg('<C-h>', 'n'))
        vim.env.TMUX = tmux
        vim.g._term_height = 0.25
        local callback = vim.fn.maparg('<C-\\>', 'n', false, true).callback
        callback()
        assert(vim.wait(1000, function() return not vim.g._term_restoring end))
        equal(math.floor(vim.g._term_height * vim.o.lines), vim.api.nvim_win_get_height(opened))
        equal(height, vim.api.nvim_win_get_height(first))
    end, debug.traceback)
    Snacks, GlobalUtils = snacks, utils
    vim.o.statuscolumn = statuscolumn
    vim.g._term_height, vim.g._term_restoring = nil, nil
    vim.cmd('tabonly!')
    vim.cmd('only!')
    assert(ok, err)
end)

test('a failed headless plugin bootstrap exits with a diagnostic', function()
    local temp = vim.fn.tempname()
    vim.fn.mkdir(temp, 'p')
    -- The fail-closed bootstrap reads the lockfile from stdpath('config') before cloning, so
    -- seed it there (XDG_CONFIG_HOME=temp below); the fake git then makes the clone fail.
    vim.fn.mkdir(temp .. '/nvim', 'p')
    vim.fn.writefile(vim.fn.readfile(config .. '/lazy-lock.json'), temp .. '/nvim/lazy-lock.json')
    local git = temp .. '/git'
    vim.fn.writefile({ '#!/bin/sh', 'echo offline >&2', 'exit 17' }, git)
    vim.fn.setfperm(git, 'rwx------')
    local result = vim.system({
        vim.v.progpath,
        '--headless',
        '-i',
        'NONE',
        '--cmd',
        'set rtp^=' .. vim.fn.fnameescape(config),
        '-u',
        config .. '/init.lua',
        '+qa',
    }, {
        env = {
            PATH = temp,
            SHELL = '/bin/sh',
            XDG_DATA_HOME = temp,
            XDG_CACHE_HOME = temp,
            XDG_CONFIG_HOME = temp,
            XDG_STATE_HOME = temp,
            NVIM_LOG_FILE = temp .. '/nvim.log',
        },
        text = true,
    }):wait(5000)
    vim.fn.delete(temp, 'rf')
    equal(1, result.code)
    assert(result.stderr:find('clone failed', 1, true))
    assert(result.stderr:find('offline', 1, true))
end)

test('Kitty title treats directory names as printable text', function()
    local term = vim.env.TERM
    vim.env.TERM = 'xterm-kitty'
    load('configs/autocmds')
    vim.env.TERM = term
    local name = vim.fn.tempname() .. '/a%tb' .. string.char(7) .. 'c'
    vim.cmd.enew()
    vim.api.nvim_buf_set_name(0, name .. '/file')
    equal(true, vim.o.title)
    local title = vim.api.nvim_eval_statusline(vim.o.titlestring, { maxwidth = 2048 }).str
    equal(name:gsub('%c', ''), title)
    vim.cmd.bwipeout()
end)

test('saving runs ESLint and the primary formatter once and honors buffer overrides', function()
    local original_utils, original_conform = GlobalUtils, package.loaded.conform
    local old_format, get_clients = vim.lsp.buf.format, vim.lsp.get_clients
    local file = vim.fn.tempname()
    local calls = {}
    local ok, err = xpcall(function()
        GlobalUtils = {
            format = load('utils/format'),
            lsp = lsp,
            merge = function(...) return vim.tbl_deep_extend('force', ...) end,
            opts = function() return {} end,
            try = function(fn) fn() end,
        }
        package.loaded.conform = {
            list_formatters = function() return { { name = 'prettier' } } end,
            format = function(opts)
                equal(vim.api.nvim_get_current_buf(), opts.bufnr)
                calls[#calls + 1] = 'prettier'
            end,
        }
        local attached = { { name = 'eslint', supports_method = function() return true end } }
        vim.lsp.get_clients = function(opts)
            return vim.tbl_filter(function(c) return not opts.name or opts.name == c.name end, attached)
        end
        vim.lsp.buf.format = function(opts)
            equal(vim.api.nvim_get_current_buf(), opts.bufnr)
            for _, c in ipairs(vim.lsp.get_clients(opts)) do
                if not opts.filter or opts.filter(c) then calls[#calls + 1] = c.name end
            end
        end
        load('plugins/formatting/conform_nvim').init()
        load('plugins/linting/eslint').opts.setup.eslint()
        GlobalUtils.format.register(lsp.formatter())
        GlobalUtils.format.setup()
        vim.cmd.edit(vim.fn.fnameescape(file))
        vim.cmd.write()
        equal({ 'eslint', 'prettier' }, calls)
        vim.b.autoformat = false
        vim.cmd.write()
        equal({ 'eslint', 'prettier' }, calls)
        vim.cmd.LazyFormat()
        equal({ 'eslint', 'prettier', 'eslint', 'prettier' }, calls)
        package.loaded.conform.list_formatters = function() return {} end
        calls = {}
        vim.b.autoformat = true
        vim.cmd.write()
        equal({ 'eslint' }, calls)
        attached[#attached + 1] = { name = 'other', supports_method = function() return true end }
        calls = {}
        vim.cmd.write()
        equal({ 'eslint', 'other' }, calls)
    end, debug.traceback)
    GlobalUtils, package.loaded.conform = original_utils, original_conform
    vim.lsp.buf.format, vim.lsp.get_clients = old_format, get_clients
    vim.fn.delete(file)
    assert(ok, err)
end)

assert(#failures == 0, table.concat(failures, '\n'))
