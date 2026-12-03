-- Parse ordinary unified diffs; unknown/combined formats retain buffer locations.
local M = {}

local function path(value)
  if not value or value == "/dev/null" then return value end
  if value:sub(1, 1) == '"' then
    -- Git's core.quotePath uses C-style escapes, not JSON escapes. Keep the
    -- quoted spelling rather than silently inventing a filesystem path.
    return value
  end
  return (value:gsub("^[ab]/", ""))
end

function M.parse(lines)
  local result = { hunks = {}, locations = {} }
  local file, hunk, old, new
  local function finish(last)
    if hunk then hunk.last = last end
    hunk = nil
  end
  for row, line in ipairs(lines) do
    if line:match("^diff %-") then
      finish(row - 1)
      file = { first = row, headers = { line } }
    elseif line:match("^@@ ") then
      finish(row - 1)
      local a, b = line:match("^@@ %-(%d+)[,%d]* %+(%d+)[,%d]* @@")
      if a and file then
        old, new = tonumber(a), tonumber(b)
        hunk = { first = row, file = file }
        result.hunks[#result.hunks + 1] = hunk
      end
    elseif hunk then
      local sign = line:sub(1, 1)
      if sign == " " or sign == "+" or sign == "-" then
        result.locations[row] = {
          old_path = file.old_path, new_path = file.new_path,
          old_line = sign ~= "+" and old or nil,
          new_line = sign ~= "-" and new or nil,
        }
        if sign ~= "+" then old = old + 1 end
        if sign ~= "-" then new = new + 1 end
      elseif sign ~= "\\" then
        finish(row - 1)
      end
    elseif file then
      if line:match("^%-%-%- ") then file.old_path = path(line:sub(5)) end
      if line:match("^%+%+%+ ") then file.new_path = path(line:sub(5)) end
      file.headers[#file.headers + 1] = line
    end
  end
  finish(#lines)
  return result
end

function M.locate(parsed, first, last)
  local locations = {}
  for row = first, last do
    local location = parsed.locations[row]
    if location then
      locations[#locations + 1] = vim.tbl_extend("force", { buffer_line = row }, location)
    end
  end
  return #locations > 0 and { diff_lines = locations } or nil
end

return M
