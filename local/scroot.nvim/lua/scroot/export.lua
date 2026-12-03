local M = {}

local function fenced(lines, language)
  local longest = 2
  for _, line in ipairs(lines) do
    for run in line:gmatch("`+") do longest = math.max(longest, #run) end
  end
  local fence = string.rep("`", longest + 1)
  local result = { fence .. (language or "text") }
  vim.list_extend(result, lines)
  result[#result + 1] = fence
  return result
end

local function location_lines(session, annotation)
  local location
  if session.source.adapter.locate then
    location = session.source.adapter.locate(session.source.context, annotation.first, annotation.last)
  else
    location = require("scroot.diff").locate(session.diff, annotation.first, annotation.last)
  end
  if not location then return {} end
  return vim.list_extend({ "Location metadata:" }, fenced({ vim.json.encode(location) }, "json"))
end

local function excerpt(session, annotation)
  for _, hunk in ipairs(session.diff.hunks) do
    if annotation.first >= hunk.first and annotation.last <= hunk.last then
      local lines = vim.deepcopy(hunk.file.headers)
      vim.list_extend(lines, vim.list_slice(session.snapshot, hunk.first, hunk.last))
      return vim.list_extend({ ("Diff context: captured source lines %d–%d; file headers included."):format(hunk.first, hunk.last), "" },
        fenced(lines, "diff"))
    end
  end
  local first = math.max(1, annotation.first - session.options.context_lines)
  local last = math.min(#session.snapshot, annotation.last + session.options.context_lines)
  return vim.list_extend({ ("Excerpt: captured source lines %d–%d."):format(first, last), "" },
    fenced(vim.list_slice(session.snapshot, first, last), #session.diff.hunks > 0 and "diff" or "text"))
end

function M.render(session)
  assert(#session.annotations > 0, "There are no annotations to export")
  local lines = {
    "# Scroot review", "", "Source: " .. session.source.metadata.label, "",
    "Line ranges refer to the captured source buffer, at review capture time.",
    "Each feedback entry identifies its selected range separately from surrounding context.", "",
    "## Source metadata", "",
  }
  local metadata = vim.tbl_extend("force", session.source.metadata, {
    captured_at = session.captured_at, filetype = session.source.context.filetype,
    source_line_count = #session.snapshot, format = "scroot-review-v1",
  })
  vim.list_extend(lines, fenced({ vim.json.encode(metadata) }, "json"))
  for _, annotation in ipairs(session.annotations) do
    local text = require("scroot.session").text(annotation)
    assert(table.concat(text, "\n"):match("%S"), ("A%d is empty; write feedback or delete it before exporting"):format(annotation.id))
    vim.list_extend(lines, { "", ("## A%d — selected source lines %d–%d"):format(annotation.id, annotation.first, annotation.last), "" })
    vim.list_extend(lines, location_lines(session, annotation))
    lines[#lines + 1] = ""
    vim.list_extend(lines, excerpt(session, annotation))
    vim.list_extend(lines, { "", "### Feedback", "" })
    vim.list_extend(lines, text)
  end
  lines[#lines + 1] = ""
  return lines
end

local function canonical(path)
  return (vim.uv or vim.loop).fs_realpath(path) or vim.fn.fnamemodify(path, ":p")
end

local function basename(path, fallback)
  local name = vim.fn.fnamemodify(path or "", ":t")
  return (name ~= "" and name or fallback):gsub("[^%w._-]+", "-"):sub(1, 60)
end

function M.write(session, path, force)
  local lines = M.render(session)
  if not path or path == "" then
    path, force = session.export_path, force or session.export_path ~= nil
    if not path then
      local metadata, context = session.source.metadata, session.source.context
      local project = basename(metadata.repository or context.cwd, "review")
      local source = basename(session.source.adapter.export_basename or metadata.path or context.name, "buffer")
      vim.fn.mkdir("/tmp/scroot", "p", 448)
      path = ("/tmp/scroot/%s-%s-%s.md"):format(project, source, session.token)
    end
  end
  path = vim.fn.fnamemodify(vim.fn.expand(path), ":p")
  local source_path = session.source.metadata.path or session.source.context.name
  assert(source_path == "" or canonical(path) ~= canonical(source_path), "Export must not overwrite the reviewed source")
  assert(vim.fn.isdirectory(path) == 0, "Export path is a directory")
  if vim.fn.filereadable(path) == 1 and not force then
    assert(vim.fn.confirm("Overwrite " .. path .. "?", "&Yes\n&No", 2) == 1, "Export cancelled")
  end
  local uv = vim.uv or vim.loop
  local temporary = path .. ".scroot-" .. tostring(uv.hrtime())
  local fd, err = uv.fs_open(temporary, "wx", 384)
  assert(fd, "Cannot create export: " .. tostring(err))
  local content = table.concat(lines, "\n")
  local written, write_err = uv.fs_write(fd, content, 0)
  uv.fs_close(fd)
  if written ~= #content then
    uv.fs_unlink(temporary)
    error("Cannot write export: " .. tostring(write_err or "incomplete write"))
  end
  local ok, rename_err = uv.fs_rename(temporary, path)
  if not ok then uv.fs_unlink(temporary); error("Cannot save export: " .. tostring(rename_err)) end
  session.export_path = path
  require("scroot.session").saved(session)
  vim.notify("Scroot: exported " .. path)
  local copied, copy_err = pcall(vim.fn.setreg, "+", path, "v")
  if not copied then vim.notify("Scroot: could not copy export path: " .. tostring(copy_err), vim.log.levels.WARN) end
  return path
end

return M
