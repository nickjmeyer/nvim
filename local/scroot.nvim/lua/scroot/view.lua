local M = {}
local namespace = vim.api.nvim_create_namespace("scroot")

function M.highlights()
  for name, link in pairs({ ScrootSign = "DiagnosticInfo", ScrootRange = "Visual" }) do
    vim.api.nvim_set_hl(0, name, { default = true, link = link })
  end
end

function M.draw(session)
  if session.ending then return end
  vim.api.nvim_buf_clear_namespace(session.bufnr, namespace, 0, -1)
  -- Reserve the automatic sign column even before any annotations exist.
  -- A buffer decoration also disappears naturally when leaving the review.
  vim.api.nvim_buf_set_extmark(session.bufnr, namespace, 0, 0, {
    id = #session.snapshot + 1, sign_text = " ", priority = 1,
  })
  local marked = {}
  for _, a in ipairs(session.annotations) do
    for row = a.first, a.last do
      if not marked[row] or a == session.active then
        vim.api.nvim_buf_set_extmark(session.bufnr, namespace, row - 1, 0, {
          id = row, sign_text = "●", sign_hl_group = "ScrootSign",
          line_hl_group = a == session.active and "ScrootRange" or nil, priority = 20,
        })
        marked[row] = true
      end
    end
  end
end

function M.source(session)
  if session.source_win and vim.api.nvim_win_is_valid(session.source_win)
    and vim.api.nvim_win_get_tabpage(session.source_win) == vim.api.nvim_get_current_tabpage()
    and vim.api.nvim_win_get_buf(session.source_win) == session.bufnr then
    vim.api.nvim_set_current_win(session.source_win)
    return
  end
  for _, win in ipairs(vim.fn.win_findbuf(session.bufnr)) do
    if vim.api.nvim_win_get_tabpage(win) == vim.api.nvim_get_current_tabpage() then
      session.source_win = win
      vim.api.nvim_set_current_win(win)
      return
    end
  end
  vim.api.nvim_set_current_buf(session.bufnr)
  session.source_win = vim.api.nvim_get_current_win()
end

function M.show(session, annotation)
  if not session.drawer or not vim.api.nvim_win_is_valid(session.drawer) then
    M.source(session)
    vim.cmd("botright " .. session.options.drawer_height .. "split")
    session.drawer = vim.api.nvim_get_current_win()
    session.drawer_options = {}
    for _, name in ipairs({ "number", "relativenumber", "winfixheight", "wrap", "winbar" }) do
      session.drawer_options[name] = vim.wo[name]
    end
    vim.wo.number, vim.wo.relativenumber = false, false
    vim.wo.winfixheight, vim.wo.wrap = true, true
  end
  vim.api.nvim_set_current_win(session.drawer)
  vim.api.nvim_win_set_buf(session.drawer, annotation.bufnr)
  session.active = annotation
  vim.wo.winbar = (" A%d · %s:%d–%d"):format(annotation.id,
    vim.fn.fnamemodify(session.source.metadata.label, ":t"):gsub("%%", "%%%%"), annotation.first, annotation.last)
  M.draw(session)
end

function M.hide(session)
  local win = session.drawer
  session.drawer = nil
  if win and vim.api.nvim_win_is_valid(win) then
    for name, value in pairs(session.drawer_options or {}) do
      vim.api.nvim_set_option_value(name, value, { win = win })
    end
    -- A user may have repurposed the split; only close our comment editor.
    local buf = vim.api.nvim_win_get_buf(win)
    if session.active and buf == session.active.bufnr then
      if #vim.api.nvim_tabpage_list_wins(vim.api.nvim_win_get_tabpage(win)) > 1 then
        vim.api.nvim_win_close(win, true)
      else
        local original = vim.api.nvim_buf_is_valid(session.source_bufnr) and session.source_bufnr
          or vim.api.nvim_create_buf(true, false)
        vim.api.nvim_win_set_buf(win, original)
      end
    end
  end
end

return M
