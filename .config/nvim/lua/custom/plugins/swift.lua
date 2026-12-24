-- Swift / iOS support.
--
-- LSP is sourcekit-lsp from the selected Xcode toolchain (/usr/bin/sourcekit-lsp is
-- the xcrun shim), not a mason package, so it always matches the SDK the project
-- builds against. On its own sourcekit-lsp only understands SwiftPM packages; an
-- .xcodeproj needs a buildServer.json from xcode-build-server (brew), which reads
-- compile flags from the last xcodebuild log. In crate that is `just ios-lsp`.
--
-- xcodebuild.nvim drives build / test / run on the simulator from <leader>X and
-- keeps buildServer.json in sync. Formatting is `swift format` through conform
-- (init.lua), on demand only: see the format_on_save comment there.

vim.api.nvim_create_autocmd('FileType', {
  pattern = 'swift',
  once = true,
  callback = function()
    require 'lspconfig' -- puts nvim-lspconfig's lsp/ configs on the runtimepath
    vim.lsp.config('sourcekit', {
      -- lspconfig also claims c/cpp/objc; clangd-less C files should not spin up sourcekit.
      filetypes = { 'swift' },
      capabilities = require('cmp_nvim_lsp').default_capabilities(),
    })
    vim.lsp.enable 'sourcekit'
  end,
})

return {
  {
    'wojciech-kulik/xcodebuild.nvim',
    ft = 'swift',
    cmd = { 'XcodebuildSetup', 'XcodebuildPicker' },
    dependencies = {
      'nvim-telescope/telescope.nvim',
      'MunifTanjim/nui.nvim',
      'mfussenegger/nvim-dap',
    },
    config = function()
      require('xcodebuild').setup {}
      -- Xcode 16+ ships lldb-dap, so no codelldb download; this registers the
      -- swift dap configuration on top of kickstart.plugins.debug.
      require('xcodebuild.integrations.dap').setup()
    end,
    keys = {
      { '<leader>XX', '<cmd>XcodebuildPicker<cr>', desc = 'Xcode: action picker' },
      { '<leader>Xb', '<cmd>XcodebuildBuild<cr>', desc = 'Xcode: [b]uild' },
      { '<leader>Xr', '<cmd>XcodebuildBuildRun<cr>', desc = 'Xcode: build and [r]un' },
      { '<leader>Xt', '<cmd>XcodebuildTest<cr>', desc = 'Xcode: [t]est' },
      { '<leader>XT', '<cmd>XcodebuildTestClass<cr>', desc = 'Xcode: [T]est class' },
      { '<leader>Xn', '<cmd>XcodebuildTestNearest<cr>', desc = 'Xcode: test [n]earest' },
      { '<leader>Xl', '<cmd>XcodebuildToggleLogs<cr>', desc = 'Xcode: toggle [l]ogs' },
      { '<leader>Xd', '<cmd>XcodebuildSelectDevice<cr>', desc = 'Xcode: select [d]evice' },
      { '<leader>Xs', '<cmd>XcodebuildSelectScheme<cr>', desc = 'Xcode: select [s]cheme' },
      { '<leader>Xq', '<cmd>Telescope quickfix<cr>', desc = 'Xcode: [q]uickfix errors' },
      { '<leader>Xx', '<cmd>XcodebuildCancel<cr>', desc = 'Xcode: cancel action' },
      {
        '<leader>XD',
        function()
          require('xcodebuild.integrations.dap').build_and_debug()
        end,
        desc = 'Xcode: build and [D]ebug',
      },
      {
        '<leader>XR',
        function()
          require('xcodebuild.integrations.dap').debug_without_build()
        end,
        desc = 'Xcode: debug without building',
      },
      {
        '<leader>XE',
        function()
          require('xcodebuild.integrations.dap').terminate_session()
        end,
        desc = 'Xcode: [E]nd debug session',
      },
    },
  },
}
