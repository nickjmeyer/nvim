if vim.g.loaded_scroot then return end
vim.g.loaded_scroot = true

vim.api.nvim_create_user_command("Scroot", function(args)
  require("scroot").command(args)
end, {
  nargs = "*", range = true, bang = true,
  complete = function(...) return require("scroot").complete(...) end,
  desc = "Review a buffer with range annotations",
})

vim.api.nvim_create_autocmd("ColorScheme", {
  group = vim.api.nvim_create_augroup("scroot_highlights", { clear = true }),
  callback = function() require("scroot.view").highlights() end,
})
