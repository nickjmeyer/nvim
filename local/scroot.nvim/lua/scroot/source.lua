local M = {}

function M.capture(bufnr, adapters)
  local context = {
    bufnr = bufnr, name = vim.api.nvim_buf_get_name(bufnr),
    buftype = vim.bo[bufnr].buftype, filetype = vim.bo[bufnr].filetype,
    modified = vim.bo[bufnr].modified, cwd = vim.fn.getcwd(),
    lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
  }
  local candidates = vim.list_extend({}, adapters or {})
  vim.list_extend(candidates, require("scroot.adapters"))
  candidates[#candidates + 1] = require("scroot.sources.file")
  candidates[#candidates + 1] = require("scroot.sources.buffer")
  for _, adapter in ipairs(candidates) do
    if adapter.matches(context) then
      local metadata = adapter.describe(context)
      assert(type(metadata) == "table", "Scroot adapter describe() must return a table")
      metadata.adapter = adapter.id
      metadata.label = metadata.label or context.name
      return { context = context, metadata = metadata, adapter = adapter }
    end
  end
end

return M
