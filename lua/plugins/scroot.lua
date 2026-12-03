-- Kept in this repository, with the same layout/API as an external plugin.
local config_root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
return {
  {
    name = "scroot.nvim",
    dir = config_root .. "/local/scroot.nvim",
    cmd = "Scroot",
    opts = {},
    config = function(plugin, opts)
      require("scroot").setup(opts)
      -- Local plugins do not go through Lazy's installation tasks.
      vim.api.nvim_cmd({ cmd = "helptags", args = { plugin.dir .. "/doc" } }, {})
    end,
  },
}
