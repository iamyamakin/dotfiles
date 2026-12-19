return {
    'alexghergh/nvim-tmux-navigation',
    cond = vim.env.TMUX ~= nil,
    opts = {
        disable_when_zoomed = true,
    },
    keys = {
        { '<c-h>', '<cmd>NvimTmuxNavigateLeft<cr>', desc = 'Left window' },
        { '<c-j>', '<cmd>NvimTmuxNavigateDown<cr>', desc = 'Down window' },
        { '<c-k>', '<cmd>NvimTmuxNavigateUp<cr>', desc = 'Up window' },
        { '<c-l>', '<cmd>NvimTmuxNavigateRight<cr>', desc = 'Right window' },
    },
}
