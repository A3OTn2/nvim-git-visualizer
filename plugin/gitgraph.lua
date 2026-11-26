if vim.g.loaded_gitgraph then return end
vim.g.loaded_gitgraph = true

vim.api.nvim_create_user_command('GitGraph', function(opts)
  require('gitgraph').open({ ref = opts.args ~= '' and opts.args or nil })
end, { nargs = '?', desc = 'View Git branch and merge graph' })

vim.api.nvim_create_autocmd('ColorScheme', { callback = function()
  if package.loaded['gitgraph'] then require('gitgraph').setup() end
end })
