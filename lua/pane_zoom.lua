local function is_split(win)
  local config = vim.api.nvim_win_get_config(win)
  return config.relative == "" and not config.external
end

local function restore()
  local zoom = vim.t.pane_zoom
  if not zoom then
    return
  end

  vim.t.pane_zoom = nil
  if vim.deep_equal(zoom.layout, vim.fn.winlayout()) then
    -- winrestcmd() expects the original window to be current during restore.
    vim.api.nvim_win_call(zoom.win, function()
      vim.cmd(zoom.restore)
    end)
  end
end

vim.keymap.set("n", "<leader>z", function()
  if vim.t.pane_zoom then
    restore()
    return
  end

  local layout = vim.fn.winlayout()
  if layout[1] == "leaf" or not is_split(0) then
    return
  end

  vim.t.pane_zoom = {
    win = vim.api.nvim_get_current_win(),
    layout = layout,
    restore = vim.fn.winrestcmd(),
  }
  vim.cmd.wincmd("_")
  vim.cmd.wincmd("|")
end, { desc = "Toggle pane zoom" })

local group = vim.api.nvim_create_augroup("PaneZoom", { clear = true })
if vim.fn.exists("##WinNewPre") == 1 then
  vim.api.nvim_create_autocmd("WinNewPre", {
    group = group,
    -- Restore dimensions before Neovim computes the new split's size.
    callback = restore,
  })
end

vim.api.nvim_create_autocmd("WinNew", {
  group = group,
  callback = function()
    local zoom = vim.t.pane_zoom
    if zoom and not vim.deep_equal(zoom.layout, vim.fn.winlayout()) then
      vim.t.pane_zoom = nil
    end
  end,
})

vim.api.nvim_create_autocmd("WinClosed", {
  group = group,
  callback = function(event)
    -- WinClosed runs before the window is removed from its tab.
    local win = tonumber(event.match)
    if vim.api.nvim_win_is_valid(win) and is_split(win) then
      local tab = vim.api.nvim_win_get_tabpage(win)
      vim.t[tab].pane_zoom = nil
    end
  end,
})
