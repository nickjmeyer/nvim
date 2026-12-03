local M = {}
local sessions, sources, comments = {}, {}, {}
local view = require("scroot.view")

function M.get(buf) return sessions[buf or vim.api.nvim_get_current_buf()] or (comments[buf or vim.api.nvim_get_current_buf()] or {}).session end
function M.current() return assert(M.get(), "Run :Scroot to start a review first") end
function M.text(annotation) return vim.api.nvim_buf_get_lines(annotation.bufnr, 0, -1, false) end

local function state(session)
  local entries = {}
  for _, a in ipairs(session.annotations) do
    entries[#entries + 1] = { a.id, a.first, a.last, M.text(a) }
  end
  return vim.json.encode(entries)
end

function M.sync(session)
  if not session.ending and vim.api.nvim_buf_is_valid(session.bufnr) then
    vim.bo[session.bufnr].modified = state(session) ~= session.saved
  end
end

function M.saved(session)
  session.saved = state(session)
  for _, a in ipairs(session.annotations) do vim.bo[a.bufnr].modified = false end
  M.sync(session)
end

function M.at(session)
  local owner = comments[vim.api.nvim_get_current_buf()]
  if owner then return owner.annotation end
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local covering
  for _, a in ipairs(session.annotations) do
    if a.last == row then return a end
    if a.first <= row and row <= a.last then covering = covering or a end
  end
  return covering
end

local function cleanup(session)
  if session.ending then return end
  session.ending = true
  sessions[session.bufnr] = nil
  if sources[session.source_bufnr] == session then sources[session.source_bufnr] = nil end
  local buffers = {}
  for buf, owner in pairs(comments) do
    if owner.session == session then comments[buf] = nil; buffers[#buffers + 1] = buf end
  end
  vim.schedule(function()
    view.hide(session)
    for _, buf in ipairs(buffers) do
      if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    end
    pcall(vim.api.nvim_del_augroup_by_id, session.group)
  end)
end

local function write_handler(session, buf)
  vim.api.nvim_create_autocmd("BufWriteCmd", { group = session.group, buffer = buf, callback = function(args)
    local path = args.match ~= vim.api.nvim_buf_get_name(buf) and args.match or nil
    require("scroot.export").write(session, path, vim.v.cmdbang == 1)
  end })
end

function M.start(options)
  local source_buf = vim.api.nvim_get_current_buf()
  if M.get(source_buf) then return M.get(source_buf) end
  local existing = sources[source_buf]
  if existing then vim.api.nvim_set_current_buf(existing.bufnr); return existing end
  local source = require("scroot.source").capture(source_buf, options.adapters)
  local buf = vim.api.nvim_create_buf(true, false)
  local session = {
    bufnr = buf, source_bufnr = source_buf, source = source, snapshot = vim.deepcopy(source.context.lines),
    annotations = {}, deleted = {}, next_id = 1, options = options,
    token = vim.fn.sha256(tostring(vim.uv.hrtime()) .. ":" .. buf):sub(1, 16),
    captured_at = os.date("!%Y-%m-%dT%H:%M:%SZ"), diff = require("scroot.diff").parse(source.context.lines),
  }
  sessions[buf], sources[source_buf] = session, session
  session.group = vim.api.nvim_create_augroup("scroot_" .. buf, { clear = true })
  vim.bo[buf].buftype, vim.bo[buf].bufhidden = "acwrite", "hide"
  vim.bo[buf].swapfile, vim.bo[buf].undofile, vim.bo[buf].modeline = false, false, false
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, session.snapshot)
  vim.api.nvim_buf_set_name(buf, "scroot://" .. buf .. "/" .. vim.fn.fnamemodify(source.metadata.label, ":t"))
  vim.bo[buf].filetype = source.context.filetype
  vim.bo[buf].modifiable = false
  M.saved(session)
  write_handler(session, buf)
  vim.api.nvim_create_autocmd({ "BufUnload", "BufDelete", "BufWipeout" }, {
    group = session.group, buffer = buf, callback = function() cleanup(session) end,
  })
  require("scroot.keymaps").attach(session, buf, false)
  vim.api.nvim_set_current_buf(buf)
  view.draw(session)
  return session
end

function M.add(first, last, text)
  local session = M.current()
  assert(vim.api.nvim_get_current_buf() == session.bufnr, "Select lines in the source snapshot")
  first = first or vim.api.nvim_win_get_cursor(0)[1]
  last = last or first
  first, last = math.min(first, last), math.max(first, last)
  assert(first >= 1 and last <= #session.snapshot, "Invalid source range")
  local buf = vim.api.nvim_create_buf(false, true)
  local a = { id = session.next_id, first = first, last = last, bufnr = buf }
  session.next_id = a.id + 1
  session.annotations[#session.annotations + 1] = a
  table.sort(session.annotations, function(x, y) return x.first < y.first or x.first == y.first and x.id < y.id end)
  comments[buf] = { session = session, annotation = a }
  vim.bo[buf].buftype, vim.bo[buf].bufhidden = "acwrite", "hide"
  vim.bo[buf].swapfile, vim.bo[buf].undofile, vim.bo[buf].modeline = false, false, false
  vim.api.nvim_buf_set_name(buf, ("scroot-comment://%s/A%d.md"):format(session.token, a.id))
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, text or { "" })
  vim.bo[buf].modified = false
  vim.bo[buf].filetype = "markdown"
  write_handler(session, buf)
  vim.api.nvim_buf_attach(buf, false, { on_lines = function()
    if session.ending then return end
    -- Mark immediately, including when :bd follows before TextChanged runs.
    vim.bo[session.bufnr].modified = true
    vim.schedule(function() M.sync(session) end)
  end })
  vim.api.nvim_create_autocmd({ "BufUnload", "BufWipeout" }, { group = session.group, buffer = buf, callback = function()
    if not comments[buf] then return end
    comments[buf] = nil
    if session.ending then return end
    for _, list in ipairs({ session.annotations, session.deleted }) do
      for i = #list, 1, -1 do if list[i] == a then table.remove(list, i) end end
    end
    vim.schedule(function()
      if not session.ending then
        if session.active == a then view.hide(session); session.active = nil end
        M.sync(session)
        view.draw(session)
      end
      if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    end)
  end })
  require("scroot.keymaps").attach(session, buf, true)
  M.sync(session)
  view.show(session, a)
  if text == nil then vim.cmd("startinsert") end
  return a.id
end

function M.edit()
  local s = M.current()
  view.show(s, assert(M.at(s), "No annotation at cursor"))
  vim.cmd("startinsert!")
end

function M.annotate()
  local s = M.current()
  if M.at(s) then return M.edit() end
  return M.add()
end

function M.delete()
  local s = M.current()
  local a = assert(M.at(s), "No annotation at cursor")
  for i, entry in ipairs(s.annotations) do if entry == a then table.remove(s.annotations, i); break end end
  s.deleted[#s.deleted + 1] = a
  vim.bo[a.bufnr].modified = false
  if s.active == a then view.hide(s); s.active = nil end
  M.sync(s)
  view.draw(s)
end

function M.restore()
  local s = M.current()
  local a = assert(table.remove(s.deleted), "No deleted annotation to restore")
  s.annotations[#s.annotations + 1] = a
  table.sort(s.annotations, function(x, y) return x.first < y.first or x.first == y.first and x.id < y.id end)
  M.sync(s)
  view.show(s, a)
end

function M.jump(direction)
  local s = M.current()
  view.source(s)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  for _ = 1, vim.v.count1 do
    local target
    if direction > 0 then
      for _, a in ipairs(s.annotations) do if a.first > row then target = a; break end end
    else
      for i = #s.annotations, 1, -1 do if s.annotations[i].first < row then target = s.annotations[i]; break end end
    end
    if not target then break end
    row = target.first
    vim.api.nvim_win_set_cursor(0, { row, 0 })
    if s.drawer and vim.api.nvim_win_is_valid(s.drawer) then view.show(s, target); view.source(s) end
  end
end

function M.close(force)
  local s = M.current()
  if vim.api.nvim_get_current_buf() ~= s.bufnr then view.hide(s); return end
  M.sync(s)
  local path = not force and not vim.bo[s.bufnr].modified and s.export_path or nil
  if not force and vim.bo[s.bufnr].modified then
    local choice = vim.fn.confirm("Scroot: unexported feedback", "&Export and close\n&Discard\n&Cancel", 3)
    if choice == 1 then path = require("scroot.export").write(s)
    elseif choice ~= 2 then return end
  end
  view.hide(s)
  if vim.api.nvim_buf_is_valid(s.source_bufnr) then vim.api.nvim_set_current_buf(s.source_bufnr)
  else vim.cmd("enew") end
  vim.api.nvim_buf_delete(s.bufnr, { force = true })
  if path then
    local ok, err = pcall(vim.fn.setreg, "+", path, "v")
    if not ok then vim.notify("Scroot: could not copy export path: " .. tostring(err), vim.log.levels.WARN) end
  end
end

return M
