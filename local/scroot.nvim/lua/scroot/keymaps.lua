local M = {}
M.defaults = { annotate = "<CR>", add = false, edit = false, delete = "d", restore = false,
  next = "]a", previous = "[a", close = "q", source = "<C-g>", help = "g?" }

function M.attach(session, buf, comment)
  local actions = {
    annotate = function() require("scroot.session").annotate() end,
    add = function() require("scroot.session").add() end,
    edit = function() require("scroot.session").edit() end,
    delete = function() require("scroot.session").delete() end,
    restore = function() require("scroot.session").restore() end,
    next = function() require("scroot.session").jump(1) end,
    previous = function() require("scroot.session").jump(-1) end,
    close = function() require("scroot.session").close() end,
    source = function() require("scroot.view").source(session) end,
    help = function() require("scroot").help() end,
  }
  for action, key in pairs(session.options.mappings) do
    if key and actions[action] and (not comment or action == "source" or action == "close" or action == "help") then
      vim.keymap.set("n", key, function()
        local ok, err = pcall(actions[action])
        if not ok then vim.notify("Scroot: " .. tostring(err), vim.log.levels.WARN) end
      end, { buffer = buf, silent = true, desc = "Scroot: " .. action })
    end
  end
  if not comment and session.options.mappings.annotate then
    vim.keymap.set("x", session.options.mappings.annotate, function()
      local first, last = vim.fn.line("v"), vim.fn.line(".")
      return ("<Esc><Cmd>lua require('scroot.session').add(%d,%d)<CR>"):format(first, last)
    end, { buffer = buf, expr = true, silent = true, desc = "Scroot: annotate selected lines" })
  end
end
return M
