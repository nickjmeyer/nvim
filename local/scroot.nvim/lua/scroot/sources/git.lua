local M = {}

function M.run(directory, ...)
  if not directory or directory == "" then return nil end
  local args = { "git", "-C", directory }
  vim.list_extend(args, { ... })
  local output = vim.fn.systemlist(args)
  if vim.v.shell_error ~= 0 then return nil end
  return output[1]
end

function M.describe(directory)
  local root = M.run(directory, "rev-parse", "--show-toplevel")
  if not root then return {} end
  return {
    repository = root,
    head_at_capture = M.run(root, "rev-parse", "HEAD"),
    branch_at_capture = M.run(root, "symbolic-ref", "--quiet", "--short", "HEAD"),
  }
end

return M
