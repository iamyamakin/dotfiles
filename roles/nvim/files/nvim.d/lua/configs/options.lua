vim.g.mapleader = ','
vim.g.loaded_node_provider = 0
vim.g.loaded_perl_provider = 0
vim.g.loaded_python3_provider = 0
vim.g.loaded_ruby_provider = 0

-- unnamedplus disables automatic OSC 52 detection. Select the provider explicitly
-- over SSH; terminal clipboard reads still require the terminal's permission.
if vim.env.SSH_CONNECTION and not vim.g.clipboard then vim.g.clipboard = 'osc52' end

local options = {
    autowrite = true,
    background = 'dark',
    backup = false,
    clipboard = 'unnamedplus',
    colorcolumn = '120',
    completeopt = 'menu,menuone,noselect',
    conceallevel = 2,
    confirm = true,
    cursorline = true,
    expandtab = true,
    fillchars = {
        diff = '╱',
        eob = ' ',
        fold = ' ',
        foldclose = '',
        foldopen = '',
        foldsep = ' ',
    },
    foldcolumn = '1',
    foldenable = true,
    foldlevel = 99,
    foldlevelstart = 99,
    foldtext = '',
    formatexpr = "v:lua.require('conform').formatexpr()",
    formatoptions = 'jcroqlnt',
    grepformat = '%f:%l:%c:%m',
    grepprg = 'rg --vimgrep',
    hidden = true,
    history = 5000,
    hlsearch = true,
    ignorecase = true,
    inccommand = 'nosplit',
    jumpoptions = 'view',
    laststatus = 3,
    linebreak = true,
    list = true,
    listchars = {
        conceal = '┊',
        eol = '↲',
        extends = '»',
        nbsp = '␣',
        precedes = '«',
        space = ' ',
        tab = '→→',
        trail = '·',
    },
    mouse = 'a',
    number = true,
    pumblend = 10,
    pumheight = 10,
    ruler = false,
    scrolloff = 7,
    sessionoptions = { 'buffers', 'curdir', 'folds', 'globals', 'help', 'skiprtp', 'tabpages', 'winsize' },
    shiftround = true,
    shiftwidth = 4,
    shortmess = vim.opt.shortmess + { c = true },
    showmode = false,
    sidescrolloff = 7,
    smartcase = true,
    smartindent = true,
    smoothscroll = true,
    spelllang = { 'en' },
    splitbelow = true,
    splitkeep = 'screen',
    splitright = true,
    signcolumn = 'yes',
    statuscolumn = '%!v:lua.GlobalUtils.statuscolumn()',
    swapfile = false,
    tabstop = 4,
    termguicolors = true,
    timeoutlen = 300,
    undofile = true,
    undolevels = 10000,
    updatetime = 400,
    virtualedit = 'block',
    wildmode = 'longest:full,full',
    winminwidth = 5,
    wrap = false,
    writebackup = false,
}

-- pcall per key on purpose: a bare loop aborts on the first bad value, and because
-- pairs() has no defined order that silently drops a different, arbitrary set of
-- options on every startup. Failing loudly per key keeps the rest applied.
for key, value in pairs(options) do
    local ok, err = pcall(function() vim.opt[key] = value end)

    if not ok then vim.notify(('Failed to set option %s: %s'):format(key, err), vim.log.levels.ERROR) end
end
