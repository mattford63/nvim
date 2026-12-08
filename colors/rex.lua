-- Neovim's colours taken from the terminal's own palette (Rex reports it; see
-- the base16-nvim spec in init.lua, which asks for it and sets vim.g.rex_palette).
-- Until the palette arrives, fall back to the nearest base16 GitHub scheme.
local p = vim.g.rex_palette
if p then
  require('base16-colorscheme').setup(p)
else
  vim.cmd.colorscheme(vim.o.background == 'light' and 'base16-github' or 'base16-github-dark')
end
-- Always 'rex', so a change to 'background' reloads this file
vim.g.colors_name = 'rex'
