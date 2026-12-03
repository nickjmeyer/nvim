local M = { id = "file" }

function M.matches(context)
  return context.buftype == "" and context.name ~= "" and not context.name:match("^%w+://")
end

function M.describe(context)
  local full_path = vim.fn.fnamemodify(context.name, ":p")
  return vim.tbl_extend("force", require("scroot.sources.git").describe(vim.fn.fnamemodify(full_path, ":h")), {
    kind = "file", path = full_path, label = full_path, modified = context.modified,
  })
end

return M
