local function augroup(name) return vim.api.nvim_create_augroup('globalutils_' .. name, { clear = true }) end

if vim.env.TERM == 'xterm-kitty' then
    vim.o.title = true
    vim.o.titlestring = "%{strtrans(substitute(expand('%:p:~:h'), '[[:cntrl:]]', '', 'g'))}"
end

vim.api.nvim_create_autocmd('WinResized', {
    group = augroup('term_height'),
    callback = function()
        if vim.g._term_restoring then return end
        for _, win in ipairs(vim.v.event.windows or {}) do
            if vim.api.nvim_win_is_valid(win) and vim.bo[vim.api.nvim_win_get_buf(win)].buftype == 'terminal' then
                vim.g._term_height = vim.api.nvim_win_get_height(win) / vim.o.lines
                break
            end
        end
    end,
})

vim.api.nvim_create_autocmd('VimLeavePre', {
    group = augroup('term_reap'),
    callback = function()
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
            if vim.bo[buf].buftype == 'terminal' then
                local job_id = vim.b[buf].terminal_job_id
                if job_id then vim.fn.jobstop(job_id) end
            end
        end
    end,
})

-- Reload the file when it changed outside of Neovim.
vim.api.nvim_create_autocmd({ 'FocusGained', 'TermClose', 'TermLeave' }, {
    group = augroup('checktime'),
    callback = function()
        if vim.o.buftype ~= 'nofile' then vim.cmd('checktime') end
    end,
})

-- Briefly highlight the yanked text.
vim.api.nvim_create_autocmd('TextYankPost', {
    group = augroup('highlight_yank'),
    callback = function() vim.hl.hl_op() end,
})

-- Equalize splits when the terminal window is resized.
vim.api.nvim_create_autocmd('VimResized', {
    group = augroup('resize_splits'),
    callback = function()
        local current_tab = vim.fn.tabpagenr()

        vim.cmd('tabdo wincmd =')
        vim.cmd('tabnext ' .. current_tab)
    end,
})

-- Restore the cursor to its last position when reopening a buffer.
vim.api.nvim_create_autocmd('BufReadPost', {
    group = augroup('last_loc'),
    callback = function(event)
        local exclude = { 'gitcommit' }
        local buf = event.buf

        if vim.tbl_contains(exclude, vim.bo[buf].filetype) or vim.b[buf].globalutils_last_loc then return end
        vim.b[buf].globalutils_last_loc = true

        local mark = vim.api.nvim_buf_get_mark(buf, '"')
        local lcount = vim.api.nvim_buf_line_count(buf)

        if mark[1] > 0 and mark[1] <= lcount then pcall(vim.api.nvim_win_set_cursor, 0, mark) end
    end,
})

-- Close scratch and tool buffers with `q`.
vim.api.nvim_create_autocmd('FileType', {
    group = augroup('close_with_q'),
    pattern = {
        'checkhealth',
        'dap-float',
        'dbout',
        'grug-far',
        'grug-far-history',
        'help',
        'qf',
        'query',
        'snacks_notif_history',
        'snacks_win',
        'trouble',
    },
    callback = function(event)
        vim.bo[event.buf].buflisted = false
        vim.schedule(function()
            vim.keymap.set('n', 'q', function()
                vim.cmd('close')
                pcall(vim.api.nvim_buf_delete, event.buf, { force = true })
            end, {
                buffer = event.buf,
                silent = true,
                desc = 'Quit buffer',
            })
        end)
    end,
})

-- Keep inline man pages out of the buffer list.
vim.api.nvim_create_autocmd('FileType', {
    group = augroup('man_unlisted'),
    pattern = { 'man' },
    callback = function(event) vim.bo[event.buf].buflisted = false end,
})

-- Wrap and spell-check prose filetypes.
vim.api.nvim_create_autocmd('FileType', {
    group = augroup('wrap_spell'),
    pattern = { 'gitcommit', 'markdown', 'plaintex', 'text', 'typst' },
    callback = function()
        vim.opt_local.wrap = true
        vim.opt_local.spell = true
    end,
})

-- Conceal hides quotes in JSON, so turn it off there.
vim.api.nvim_create_autocmd('FileType', {
    group = augroup('json_conceal'),
    pattern = { 'json', 'json5', 'jsonc' },
    callback = function() vim.opt_local.conceallevel = 0 end,
})

-- Create missing intermediate directories when writing a file.
vim.api.nvim_create_autocmd('BufWritePre', {
    group = augroup('auto_create_dir'),
    callback = function(event)
        if event.match:match('^%w%w+:[\\/][\\/]') then return end

        local file = vim.uv.fs_realpath(event.match) or event.match

        vim.fn.mkdir(vim.fn.fnamemodify(file, ':p:h'), 'p')
    end,
})
