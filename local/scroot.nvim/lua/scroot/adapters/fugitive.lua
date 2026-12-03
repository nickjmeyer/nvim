local M = { id = "fugitive", export_basename = "git" }

local function call(name, ...)
  if vim.fn.exists("*" .. name) ~= 1 then return nil end
  local ok, result = pcall(vim.fn[name], ...)
  if ok then return result end
end

function M.matches(context)
  if context.name:match("^fugitive://") then return true end
  -- Pass the buffer explicitly. FugitiveResult() without an argument
  -- describes the last command, which may be unrelated to the reviewed buffer.
  local result = call("FugitiveResult", context.bufnr)
  return type(result) == "table" and result.git_dir ~= nil and result.git_dir ~= ""
end

function M.describe(context)
  local result = call("FugitiveResult", context.bufnr) or {}
  local root = call("FugitiveWorkTree", context.bufnr)
  local directory = call("FugitiveGitDir", context.bufnr)
  if not root or root == "" then
    root = require("scroot.sources.git").run(context.cwd, "--git-dir=" .. (result.git_dir or directory or ""), "rev-parse", "--show-toplevel")
  end
  local metadata = require("scroot.sources.git").describe(root)
  metadata.kind, metadata.label = "fugitive", context.name
  metadata.buffer_name, metadata.git_dir = context.name, result.git_dir or directory
  if type(result.args) == "table" and #result.args > 0 then
    metadata.git_arguments = vim.deepcopy(result.args)
    metadata.label = "git " .. table.concat(result.args, " ")
  end
  -- :Git show output identifies the reviewed commit independently of HEAD.
  for _, line in ipairs(context.lines) do
    local commit = line:match("^commit (%x+)")
    if commit and #commit >= 40 then metadata.reviewed_commit = commit; break end
    if line:match("^diff %-") then break end
  end
  return metadata
end

return M
