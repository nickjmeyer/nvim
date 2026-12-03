local M = { id = "buffer" }
function M.matches() return true end
function M.describe(context)
  return {
    kind = "buffer", label = context.name ~= "" and context.name or "[No Name]",
    buffer_name = context.name, filetype = context.filetype, buftype = context.buftype,
  }
end
return M
