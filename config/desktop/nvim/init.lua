-- Inator Omarchy-style Neovim defaults
vim.o.number = true
vim.o.relativenumber = true
vim.o.tabstop = 4
vim.o.shiftwidth = 4
vim.o.expandtab = true
vim.o.smartindent = true
vim.o.cursorline = true
vim.o.signcolumn = 'yes'
vim.o.termguicolors = true
vim.o.ignorecase = true
vim.o.smartcase = true
vim.o.clipboard = 'unnamedplus'

local ok, inator_theme = pcall(require, 'inator_theme')
if ok and type(inator_theme.apply) == 'function' then
  inator_theme.apply()
end
