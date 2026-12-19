return {
    'mason-org/mason.nvim',
    build = ':MasonUpdate',
    cmd = 'Mason',
    opts = {
        ensure_installed = {
            'gitleaks',
        },
    },
    opts_extend = { 'ensure_installed' },
    config = function(_, opts)
        require('mason').setup(opts)

        local mason_registry = require('mason-registry')

        mason_registry:on('package:install:success', function()
            vim.defer_fn(
                function()
                    require('lazy.core.handler.event').trigger({
                        event = 'FileType',
                        buf = vim.api.nvim_get_current_buf(),
                    })
                end,
                100
            )
        end)

        -- opts_extend concatenates every spec's ensure_installed without deduplication, so a
        -- tool several language specs share (prettier, biome) appears many times. On a fresh
        -- machine the second p:install() for the same package hits mason's
        -- "Package is already installing" assert and the whole config fails.
        mason_registry.refresh(function()
            for _, tool in ipairs(GlobalUtils.dedup(opts.ensure_installed)) do
                local p = mason_registry.get_package(tool)

                if not p:is_installed() and not p:is_installing() then p:install() end
            end
        end)
    end,
}
