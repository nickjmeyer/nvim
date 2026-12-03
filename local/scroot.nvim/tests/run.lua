-- Run from the plugin root: nvim --headless -u NONE -i NONE -l tests/run.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.runtimepath:prepend(root)
-- Keep export tests independent of the host clipboard provider.
local clipboard = { {}, "v" }
vim.g.clipboard = {
  name = "scroot-tests",
  copy = {
    ["+"] = function(lines, regtype) clipboard = { lines, regtype } end,
    ["*"] = function() end,
  },
  paste = { ["+"] = function() return clipboard end, ["*"] = function() return { {}, "v" } end },
  cache_enabled = 0,
}
vim.cmd("runtime plugin/scroot.lua")

local scroot = require("scroot")
local sessions = require("scroot.session")
local exporter = require("scroot.export")
local view = require("scroot.view")
local tests, passed = {}, 0
vim.notify = function() end

local function eq(expected, actual)
  if not vim.deep_equal(expected, actual) then
    error("expected " .. vim.inspect(expected) .. ", got " .. vim.inspect(actual), 2)
  end
end
local function contains(text, fragment) assert(text:find(fragment, 1, true), "missing: " .. fragment) end
local function read_export(path)
  return table.concat(vim.fn.readfile(path), "\n")
end
local function expect_clipboard(text)
  eq({ { text }, "v" }, clipboard)
end
local function rejects(fn, fragment)
  local ok, err = pcall(fn)
  assert(not ok, "expected failure")
  if fragment then contains(tostring(err), fragment) end
end
local function source(lines, name)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(buf)
  if name then vim.api.nvim_buf_set_name(buf, name) end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  return buf
end
local function start(lines, name, config)
  scroot.setup(config or {})
  local buf = source(lines, name)
  return scroot.start(), buf
end
local function cursor(row) vim.api.nvim_win_set_cursor(0, { row, 0 }) end
local function edit_comment()
  sessions.edit()
  vim.cmd("stopinsert")
end
local function flush(session)
  vim.wait(20, function() return false end, 1)
  sessions.sync(session)
end
local function normal(session, keys)
  vim.cmd("normal! " .. keys)
  flush(session)
end
local function feed(session, keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "xt", false)
  flush(session)
end
local function text(session, a, lines)
  vim.bo[a.bufnr].undolevels = vim.bo[a.bufnr].undolevels
  vim.api.nvim_buf_set_lines(a.bufnr, 0, -1, false, lines)
  vim.bo[a.bufnr].undolevels = vim.bo[a.bufnr].undolevels
  flush(session)
end
local function snapshot(s)
  view.hide(s)
  vim.api.nvim_set_current_buf(s.bufnr)
end
local function test(name, fn) tests[#tests + 1] = { name, fn } end

test("capture is immutable and start reuses the session", function()
  local s, original = start({ "one", "two", "three" })
  eq({ "one", "two", "three" }, s.snapshot)
  eq(false, vim.bo[s.bufnr].modifiable)
  rejects(function() vim.api.nvim_buf_set_lines(s.bufnr, 0, 1, false, { "changed" }) end, "modifiable")
  eq(s, scroot.start())
  vim.api.nvim_set_current_buf(original)
  vim.api.nvim_buf_set_lines(original, 0, 1, false, { "changed elsewhere" })
  eq(s, scroot.start())
  eq("one", s.snapshot[1])
  vim.api.nvim_buf_delete(original, { force = true })
  eq(s, sessions.current())
end)

test("drawer spans the tab and reuses unlisted Markdown buffers", function()
  vim.cmd("filetype plugin indent on")
  local lines = { "local text = [[", "source", "]]" }
  local original = source(lines)
  vim.bo[original].filetype = "lua"
  local shiftwidth = vim.bo[original].shiftwidth
  scroot.setup()
  local s = scroot.start()
  eq("lua", vim.bo[s.bufnr].filetype)
  vim.cmd("vsplit")
  local source_win = vim.api.nvim_get_current_win()
  local first_comment = { "```lua", "unfinished fence" }
  sessions.add(1, 2, first_comment)
  local a = s.annotations[1]
  local drawer = s.drawer
  eq(0, vim.api.nvim_win_get_position(drawer)[2])
  eq(vim.o.columns, vim.api.nvim_win_get_width(drawer))
  eq(false, vim.bo[a.bufnr].buflisted)
  eq("markdown", vim.bo[a.bufnr].filetype)
  eq("hide", vim.bo[a.bufnr].bufhidden)
  view.source(s)
  sessions.add(2, 3, { "# Independent comment" })
  local b = s.annotations[2]
  eq(drawer, s.drawer)
  assert(a.bufnr ~= b.bufnr)
  eq("markdown", vim.bo[b.bufnr].filetype)
  view.source(s)
  cursor(1)
  edit_comment()
  eq(a.bufnr, vim.api.nvim_get_current_buf())
  eq(first_comment, sessions.text(a))
  eq(source_win, s.source_win)
  eq(shiftwidth, vim.bo[original].shiftwidth)
  eq(lines, vim.api.nvim_buf_get_lines(original, 0, -1, false))
  eq(lines, vim.api.nvim_buf_get_lines(s.bufnr, 0, -1, false))
end)

test("comment undo histories survive switching and drawer closure", function()
  local s = start({ "one", "two" })
  sessions.add(1, 1, { "first" })
  local a = s.annotations[1]
  text(s, a, { "changed" })
  sessions.close() -- Comment close only hides the drawer.
  assert(sessions.get(s.bufnr))
  assert(vim.api.nvim_buf_is_valid(a.bufnr))
  sessions.add(2, 2, { "second" })
  local b = s.annotations[2]
  text(s, b, { "other change" })
  view.source(s)
  cursor(1)
  edit_comment()
  normal(s, "u")
  eq({ "first" }, sessions.text(a))
  eq({ "other change" }, sessions.text(b))
  normal(s, string.char(18))
  eq({ "changed" }, sessions.text(a))
end)

test("gutter stays reserved before annotations and after deleting the last one", function()
  local original = source({ "one", "two" })
  vim.wo.signcolumn = "auto"
  vim.cmd("redraw!")
  local before = vim.fn.screenpos(0, 1, 1).col
  scroot.setup()
  local s = scroot.start()
  vim.cmd("redraw!")
  local reserved = vim.fn.screenpos(0, 1, 1).col
  assert(reserved > before)
  sessions.add(2, 2, { "feedback" })
  view.source(s)
  vim.cmd("redraw!")
  eq(reserved, vim.fn.screenpos(0, 1, 1).col)
  cursor(2)
  sessions.delete()
  vim.cmd("redraw!")
  eq(reserved, vim.fn.screenpos(0, 1, 1).col)
  vim.api.nvim_set_current_buf(original)
  vim.cmd("redraw!")
  eq(before, vim.fn.screenpos(0, 1, 1).col)
  eq("auto", vim.wo.signcolumn)
end)

test("gutter marks cover overlapping source ranges and navigation uses snapshot lines", function()
  local s = start({ "one", "two", "three", "four" })
  sessions.add(1, 2, { "first" })
  snapshot(s)
  sessions.add(2, 3, { "overlap" })
  snapshot(s)
  local marks = vim.api.nvim_buf_get_extmarks(s.bufnr, vim.api.nvim_get_namespaces().scroot, 0, -1, { details = true })
  marks = vim.tbl_filter(function(mark) return vim.trim(mark[4].sign_text or "") == "●" end, marks)
  eq(3, #marks)
  for i, mark in ipairs(marks) do eq(i - 1, mark[2]); eq("●", vim.trim(mark[4].sign_text)) end
  cursor(1)
  sessions.jump(1)
  eq(2, vim.api.nvim_win_get_cursor(0)[1])
  sessions.jump(-1)
  eq(1, vim.api.nvim_win_get_cursor(0)[1])
  cursor(2)
  eq(1, sessions.at(s).id) -- Prefer annotation ending at this line.
end)

test("delete and restore retain annotation identity text and undo", function()
  local s = start({ "one", "two" })
  sessions.add(1, 2, { "first" })
  local a = s.annotations[1]
  text(s, a, { "edited" })
  sessions.delete()
  eq(0, #s.annotations)
  eq(nil, s.drawer)
  sessions.restore()
  eq(a, s.annotations[1])
  eq({ "edited" }, sessions.text(a))
  normal(s, "u")
  eq({ "first" }, sessions.text(a))
end)

test("ordinary comment editing and visual source selections", function()
  local s = start({ "one", "two", "three", "four" })
  cursor(2)
  feed(s, "Vj<CR>quick comment<Esc>")
  local a = s.annotations[1]
  eq({ 2, 3 }, { a.first, a.last })
  eq({ "quick comment" }, sessions.text(a))
  eq("", vim.fn.maparg("<CR>", "n"))
  eq("", vim.fn.maparg("d", "n"))
  eq("", vim.fn.maparg("=", "n"))
  cursor(1)
  feed(s, "0vawd")
  eq({ "comment" }, sessions.text(a))
  feed(s, "<C-g>")
  eq(s.bufnr, vim.api.nvim_get_current_buf())
  feed(s, "<CR> appended<Esc>")
  eq(1, #s.annotations)
  eq({ "comment appended" }, sessions.text(a))
end)

test("unexported feedback protects raw bdelete and close supports cancel export discard", function()
  vim.fn.setreg("+", "unchanged", "v")
  local s = start({ "one", "two" })
  sessions.add(1, 1, { "feedback" })
  sessions.close() -- Closing just the drawer does not touch the clipboard.
  expect_clipboard("unchanged")
  snapshot(s)
  rejects(function() vim.cmd("bdelete") end, "No write")
  local confirm = vim.fn.confirm
  vim.fn.confirm = function() return 3 end
  sessions.close()
  eq(s, sessions.get())
  expect_clipboard("unchanged")
  vim.fn.confirm = function() return 1 end
  sessions.close()
  flush(s)
  eq(nil, sessions.get(s.bufnr))
  expect_clipboard(s.export_path)
  assert(not vim.api.nvim_buf_is_valid(s.annotations[1].bufnr))
  contains(read_export(s.export_path), "feedback")
  vim.fn.delete(s.export_path)
  vim.fn.setreg("+", "preserved", "v")
  local other = start({ "one" })
  sessions.add(1, 1, { "feedback" })
  snapshot(other)
  vim.fn.confirm = function() return 2 end
  sessions.close()
  flush(other)
  eq(nil, sessions.get(other.bufnr))
  expect_clipboard("preserved")
  local saved = start({ "one" })
  sessions.add(1, 1, { "already saved" })
  local path = exporter.write(saved)
  snapshot(saved)
  sessions.close()
  flush(saved)
  expect_clipboard(path)
  eq(nil, sessions.get(saved.bufnr))
  vim.fn.delete(path)
  vim.fn.confirm = confirm
end)

test("failed export keeps the session and drawer buffers alive", function()
  local s = start({ "one" })
  sessions.add(1, 1, { "" })
  snapshot(s)
  local confirm = vim.fn.confirm
  vim.fn.confirm = function() return 1 end
  rejects(function() sessions.close() end, "A1 is empty")
  vim.fn.confirm = confirm
  eq(s, sessions.get())
  assert(vim.api.nvim_buf_is_valid(s.annotations[1].bufnr))
end)

test("deleting or wiping source cleans active and deleted annotation buffers", function()
  for _, wipe in ipairs({ false, true }) do
    local s, original = start({ "one", "two" })
    sessions.add(1, 1, { "deleted comment" })
    local a = s.annotations[1]
    sessions.delete()
    sessions.add(2, 2, { "active comment" })
    local b, drawer = s.annotations[1], s.drawer
    vim.api.nvim_buf_delete(s.bufnr, { force = true, unload = not wipe })
    flush(s)
    eq(nil, sessions.get(s.bufnr))
    assert(not vim.api.nvim_buf_is_valid(a.bufnr))
    assert(not vim.api.nvim_buf_is_valid(b.bufnr))
    if vim.api.nvim_win_is_valid(drawer) then
      eq(1, #vim.api.nvim_list_wins()) -- Nvim must retain a final window.
      eq(original, vim.api.nvim_win_get_buf(drawer))
    end
    vim.api.nvim_set_current_buf(original)
    local fresh = scroot.start()
    assert(fresh.bufnr ~= s.bufnr)
  end
end)

test("hiding the main review leaves the drawer and retains comments", function()
  local s, original = start({ "one", "two" })
  sessions.add(1, 1, { "keep me" })
  local a = s.annotations[1]
  view.source(s)
  vim.api.nvim_set_current_buf(original)
  flush(s)
  assert(vim.api.nvim_win_is_valid(s.drawer))
  eq({ "keep me" }, sessions.text(a))
  scroot.start()
  cursor(1)
  edit_comment()
  eq(a.bufnr, vim.api.nvim_get_current_buf())
end)

test("reopening reuses a repurposed drawer and preserves both buffers", function()
  local s = start({ "one", "two" })
  sessions.add(1, 1, { "feedback" })
  local a, drawer = s.annotations[1], s.drawer
  text(s, a, { "edited feedback" })
  local other = source({ "unsaved other file" })
  flush(s)
  eq(drawer, s.drawer)
  view.source(s)
  cursor(1)
  edit_comment()
  eq(drawer, s.drawer)
  eq(drawer, vim.api.nvim_get_current_win())
  eq(a.bufnr, vim.api.nvim_get_current_buf())
  eq({ "edited feedback" }, sessions.text(a))
  eq({ "unsaved other file" }, vim.api.nvim_buf_get_lines(other, 0, -1, false))
  assert(vim.bo[other].modified)
  vim.api.nvim_win_close(drawer, true)
  cursor(1)
  edit_comment()
  assert(s.drawer ~= drawer)
  eq(a.bufnr, vim.api.nvim_get_current_buf())
end)

test("tab changes retain the drawer and reopening reuses its original window", function()
  local s = start({ "one" })
  sessions.add(1, 1, { "feedback" })
  local drawer, tab = s.drawer, vim.api.nvim_get_current_tabpage()
  vim.cmd("tabnew")
  flush(s)
  eq(drawer, s.drawer)
  assert(vim.api.nvim_win_is_valid(drawer))
  vim.api.nvim_set_current_buf(s.bufnr)
  edit_comment()
  eq(tab, vim.api.nvim_get_current_tabpage())
  eq(drawer, vim.api.nvim_get_current_win())
  vim.cmd("tabonly!")
end)

test("session cleanup preserves a drawer displaying an unrelated buffer", function()
  local s = start({ "one" })
  sessions.add(1, 1, { "feedback" })
  local a, drawer = s.annotations[1], s.drawer
  local other = source({ "unsaved other file" })
  vim.api.nvim_buf_delete(s.bufnr, { force = true })
  flush(s)
  eq(nil, sessions.get(s.bufnr))
  assert(not vim.api.nvim_buf_is_valid(a.bufnr))
  assert(vim.api.nvim_win_is_valid(drawer))
  eq(other, vim.api.nvim_win_get_buf(drawer))
  eq({ "unsaved other file" }, vim.api.nvim_buf_get_lines(other, 0, -1, false))
  assert(vim.bo[other].modified)
end)

test("native write exports all comments from either buffer and undo marks review dirty", function()
  local s = start({ "one", "two" })
  sessions.add(1, 1, { "first" })
  local a = s.annotations[1]
  snapshot(s)
  sessions.add(2, 2, { "second" })
  local b = s.annotations[2]
  vim.cmd("write")
  local path = s.export_path
  assert(path:match("^/tmp/scroot/.*%.md$"))
  eq(false, vim.bo[s.bufnr].modified)
  eq(false, vim.bo[a.bufnr].modified)
  eq(false, vim.bo[b.bufnr].modified)
  text(s, b, { "changed" })
  snapshot(s)
  vim.cmd("write")
  eq(path, s.export_path)
  local output = read_export(path)
  contains(output, "first")
  contains(output, "changed")
  view.show(s, b)
  normal(s, "u")
  eq(true, vim.bo[s.bufnr].modified)
  normal(s, string.char(18))
  eq(false, vim.bo[s.bufnr].modified)
  vim.fn.delete(path)
end)

test("native x exports comment edits and leaves a failed export open", function()
  local s = start({ "one" })
  sessions.add(1, 1, { "feedback" })
  local a, win = s.annotations[1], s.drawer
  text(s, a, { "" })
  rejects(function() vim.cmd("x") end, "A1 is empty")
  assert(vim.api.nvim_win_is_valid(win))
  text(s, a, { "finished" })
  vim.cmd("x")
  flush(s)
  assert(not vim.api.nvim_win_is_valid(win))
  eq(false, vim.bo[s.bufnr].modified)
  contains(read_export(s.export_path), "finished")
  vim.fn.delete(s.export_path)
end)

test("explicitly unloading a comment removes it without leaving an invalid annotation", function()
  local s = start({ "one" })
  sessions.add(1, 1, { "feedback" })
  local a = s.annotations[1]
  vim.api.nvim_buf_delete(a.bufnr, { force = true, unload = true })
  flush(s)
  eq(0, #s.annotations)
  assert(not vim.api.nvim_buf_is_valid(a.bufnr))
  eq(nil, s.drawer)
end)

test("repository close binding preserves the comment pane and closes saved reviews", function()
  local config_root = root .. "/../.."
  local config = config_root .. "/init.lua"
  if vim.fn.filereadable(config) == 0 or vim.fn.filereadable(config_root .. "/lua/buffer_mru.lua") == 0 then return end
  vim.opt.runtimepath:prepend(config_root)
  require("buffer_mru")
  local lines, selected, mapping = vim.fn.readfile(config), false, {}
  for _, line in ipairs(lines) do
    if line == "-- Close buffer without closing window." then selected = true end
    if line == "-- Print MRU buffers." then break end
    if selected then mapping[#mapping + 1] = line end
  end
  assert(loadstring(table.concat(mapping, "\n")))()
  local s = start({ "one" })
  sessions.add(1, 1, { "feedback" })
  local a = s.annotations[1]
  local close = vim.fn.maparg("<leader>bc", "n", false, true).callback
  local drawer = s.drawer
  close()
  flush(s)
  assert(vim.api.nvim_win_is_valid(drawer))
  eq(drawer, vim.api.nvim_get_current_win())
  eq(nil, s.drawer)
  eq(0, #s.annotations)
  assert(not vim.api.nvim_buf_is_valid(a.bufnr))
  snapshot(s)
  sessions.add(1, 1, { "feedback" })
  a = s.annotations[1]
  local path = exporter.write(s)
  snapshot(s)
  close()
  flush(s)
  eq(nil, sessions.get(s.bufnr))
  assert(not vim.api.nvim_buf_is_valid(a.bufnr))
  vim.fn.delete(path)
end)

test("export excerpts, empty comments and source path protection", function()
  vim.fn.setreg("+", "unchanged", "v")
  local path = vim.fn.tempname() .. ".md"
  local s = start({ "outside", "context", "selected", "context", "outside" }, path, { context_lines = 1 })
  sessions.add(3, 3, { "Please explain.", "```", "example", "```" })
  local output = table.concat(exporter.render(s), "\n")
  contains(output, "selected source lines 3–3")
  contains(output, "context\nselected\ncontext")
  assert(not output:find("outside", 1, true))
  contains(output, path)
  rejects(function() exporter.write(s, path, true) end, "overwrite the reviewed source")
  expect_clipboard("unchanged")
  local export_path = vim.fn.tempname() .. " review.md"
  local sequence = vim.fn.undotree().seq_cur
  eq(export_path, exporter.write(s, export_path))
  expect_clipboard(export_path)
  local first_export = vim.fn.readfile(export_path)
  eq(exporter.render(s), vim.list_extend(first_export, { "" }))
  text(s, s.annotations[1], { "Updated feedback" })
  vim.fn.setreg("+", "changed clipboard", "v")
  exporter.write(s)
  expect_clipboard(export_path)
  contains(read_export(export_path), "Updated feedback")
  assert(vim.fn.undotree().seq_cur > sequence)
  local after_edit = vim.fn.undotree().seq_cur
  exporter.write(s, export_path, true)
  eq(after_edit, vim.fn.undotree().seq_cur)
  text(s, s.annotations[1], { "  " })
  vim.fn.setreg("+", "preserved", "v")
  rejects(function() exporter.write(s) end, "A1 is empty")
  expect_clipboard("preserved")
  vim.fn.delete(export_path)
end)


test("source fences cannot terminate an exported excerpt", function()
  local s = start({ "```", "embedded markdown", "```" }, nil, { context_lines = 0 })
  sessions.add(1, 3, { "Explain" })
  contains(table.concat(exporter.render(s), "\n"), "````text\n```\nembedded markdown\n```\n````")
end)


test("native write accepts a destination and protects the source even with bang", function()
  local source_path = vim.fn.tempname() .. ".lua"
  local s = start({ "source" }, source_path)
  sessions.add(1, 1, { "feedback" })
  local path = vim.fn.tempname() .. " review.md"
  vim.api.nvim_cmd({ cmd = "write", args = { path } }, {})
  eq(path, s.export_path)
  text(s, s.annotations[1], { "updated" })
  vim.api.nvim_cmd({ cmd = "write", args = { path }, bang = true }, {})
  contains(read_export(path), "updated")
  -- Nvim may reject a destination already loaded in another buffer before
  -- dispatching BufWriteCmd; either way, the reviewed source must stay intact.
  rejects(function() vim.api.nvim_cmd({ cmd = "write", args = { source_path }, bang = true }, {}) end)
  eq(0, vim.fn.filereadable(source_path))
  eq(path, s.export_path)
  vim.fn.delete(path)
end)


test("export command accepts escaped spaces and cancellation preserves output", function()
  local s = start({ "one", "two" })
  sessions.add(1, 1, { "feedback" })
  local path = vim.fn.tempname() .. " with spaces.md"
  vim.cmd("Scroot export " .. vim.fn.fnameescape(path))
  eq(path, s.export_path)
  local original = vim.fn.readfile(path)
  local confirm = vim.fn.confirm
  vim.fn.confirm = function() return 2 end
  text(s, s.annotations[1], { "changed" })
  rejects(function() exporter.write(s, path) end, "cancelled")
  vim.fn.confirm = confirm
  eq(original, vim.fn.readfile(path))
  rejects(function() exporter.write(s, path .. "/missing/output.md", true) end, "Cannot create export")
  eq(path, s.export_path)
  vim.fn.delete(path)
end)


test("diff exports preserve enclosing hunks and map old/new lines", function()
  local lines = {
    "commit 0123456789012345678901234567890123456789", "", "diff --git a/a.lua b/a.lua",
    "index 1234567..abcdef0 100644", "--- a/a.lua", "+++ b/a.lua", "@@ -10,3 +10,3 @@",
    " unchanged", "-old", "+new", " tail", "diff --git a/b.lua b/b.lua",
    "--- a/b.lua", "+++ b/b.lua", "@@ -1 +1 @@", "-other", "+unrelated",
  }
  local s = start(lines, nil, { context_lines = 0 })
  sessions.add(9, 10, { "Handle both cases" })
  local output = table.concat(exporter.render(s), "\n")
  contains(output, "diff --git a/a.lua b/a.lua")
  contains(output, "@@ -10,3 +10,3 @@\n unchanged\n-old\n+new\n tail")
  assert(not output:find("unrelated", 1, true))
  local locations = require("scroot.diff").locate(s.diff, 9, 10).diff_lines
  eq({ 11, nil, "a.lua" }, { locations[1].old_line, locations[1].new_line, locations[1].old_path })
  eq({ nil, 11, "a.lua" }, { locations[2].old_line, locations[2].new_line, locations[2].new_path })
end)


test("custom adapters take precedence and optional locations export", function()
  local s = start({ "custom content" }, nil, { adapters = { {
    id = "custom", matches = function() return true end,
    describe = function() return { label = "Example source", revision = "r1" } end,
    locate = function(_, first, last) return { original = { first, last } } end,
  } } })
  sessions.add(1, 1, { "Feedback" })
  local output = table.concat(exporter.render(s), "\n")
  contains(output, '"adapter":"custom"')
  contains(output, '"original":[1,1]')
end)


test("real Fugitive diff content captures command, repository and reviewed commit", function()
  local fugitive = vim.env.SCROOT_FUGITIVE
  if not fugitive or fugitive == "" then return end
  vim.opt.runtimepath:prepend(fugitive)
  vim.cmd("runtime plugin/fugitive.vim")
  local repository = vim.fn.tempname()
  vim.fn.mkdir(repository, "p")
  local function git(...)
    local args = { "git", "-C", repository }
    vim.list_extend(args, { ... })
    local output = vim.fn.systemlist(args)
    assert(vim.v.shell_error == 0, table.concat(output, "\n"))
    return output[1]
  end
  git("init", "-q")
  vim.fn.writefile({ "old" }, repository .. "/example.txt")
  git("add", "example.txt")
  git("-c", "user.name=Scroot Test", "-c", "user.email=scroot@example.invalid", "-c", "commit.gpgsign=false", "commit", "-qm", "fixture")
  local commit = git("rev-parse", "HEAD")
  vim.cmd.edit(repository .. "/example.txt")
  vim.cmd("Git show HEAD")
  assert(vim.wait(5000, function()
    local result = vim.fn.FugitiveResult(vim.api.nvim_get_current_buf())
    return type(result) == "table" and result.exit_status == 0
  end, 10), "Fugitive did not produce a pager buffer")
  scroot.setup()
  local s = scroot.start()
  eq("fugitive", s.source.metadata.adapter)
  eq(repository, s.source.metadata.repository)
  eq(commit, s.source.metadata.reviewed_commit)
  eq({ "show", "HEAD" }, s.source.metadata.git_arguments)
  assert(#s.diff.hunks > 0)
  sessions.add(s.diff.hunks[1].first, s.diff.hunks[1].first, { "Commit feedback" })
  local export_path = exporter.write(s)
  assert(vim.endswith(export_path, "-git-" .. s.token .. ".md"))
  vim.fn.delete(export_path)
  vim.api.nvim_buf_delete(s.bufnr, { force = true })
  vim.fn.writefile({ "new" }, repository .. "/example.txt")
  for _, staged in ipairs({ false, true }) do
    if staged then git("add", "example.txt") end
    vim.cmd.edit(repository .. "/example.txt")
    vim.cmd(staged and "Git diff --cached" or "Git diff")
    assert(vim.wait(5000, function()
      return vim.fn.FugitiveResult(vim.api.nvim_get_current_buf()).exit_status == 0
    end, 10))
    local review = scroot.start()
    eq("fugitive", review.source.metadata.adapter)
    eq(staged and { "diff", "--cached" } or { "diff" }, review.source.metadata.git_arguments)
    eq(nil, review.source.metadata.reviewed_commit)
    eq(commit, review.source.metadata.head_at_capture)
    assert(#review.diff.hunks > 0)
    vim.api.nvim_buf_delete(review.bufnr, { force = true })
  end
  vim.fn.delete(repository, "rf")
end)

local ok, err = xpcall(function()
  for _, entry in ipairs(tests) do
    vim.cmd("stopinsert")
    vim.cmd("silent! only!")
    entry[2]()
    passed = passed + 1
    print("PASS " .. entry[1])
  end
end, debug.traceback)
if not ok then
  io.stderr:write("FAIL " .. tests[passed + 1][1] .. "\n" .. err .. "\n")
  vim.cmd("cquit 1")
else
  print(("Scroot: %d tests passed"):format(passed))
  vim.cmd("qa!")
end
