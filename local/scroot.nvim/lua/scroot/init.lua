local M = {}
local options

function M.setup(config)
  assert(vim.fn.has("nvim-0.12") == 1, "Scroot requires Neovim 0.12 or newer")
  config = config or {}
  options = {
    drawer_height = config.drawer_height or 10,
    context_lines = config.context_lines == nil and 3 or config.context_lines,
    adapters = config.adapters or {},
    mappings = config.mappings == false and {} or vim.tbl_extend("force", require("scroot.keymaps").defaults, config.mappings or {}),
  }
  assert(type(options.context_lines) == "number" and options.context_lines >= 0 and options.context_lines % 1 == 0,
    "Scroot context_lines must be a nonnegative integer")
  assert(type(options.drawer_height) == "number" and options.drawer_height >= 1 and options.drawer_height % 1 == 0,
    "Scroot drawer_height must be a positive integer")
  require("scroot.view").highlights()
end

function M.start()
  if not options then M.setup() end
  return require("scroot.session").start(options)
end

function M.help()
  if not options then M.setup() end
  local lines = { "Scroot — review a captured buffer", "", "Review shortcuts (Normal mode):" }
  for _, action in ipairs({ "annotate", "add", "edit", "delete", "restore", "next", "previous", "source", "close", "help" }) do
    local key = options.mappings[action]
    if key then lines[#lines + 1] = ("  %-10s %s"):format(key, action) end
  end
  vim.list_extend(lines, { "", "Select source lines and press Enter to write in the bottom Markdown drawer.",
    "Comments have independent native undo histories. :Scroot restore restores a deleted annotation.",
    "CTRL-G returns to the source; q closes the drawer or ends the review with an unsaved-feedback prompt.",
    "Use :w to export the review, :w path to choose a destination, or :x to export and close this window.",
    "", "See :help scroot for configuration and adapters." })
  vim.notify(table.concat(lines, "\n"), vim.log.levels.INFO)
end

local commands = {
  annotate = function() require("scroot.session").annotate() end,
  add = function(args) require("scroot.session").add(args.line1, args.line2) end,
  edit = function() require("scroot.session").edit() end,
  delete = function() require("scroot.session").delete() end,
  restore = function() require("scroot.session").restore() end,
  close = function(args) require("scroot.session").close(args.bang) end,
  source = function() require("scroot.view").source(require("scroot.session").current()) end,
  export = function(args)
    local path = #args.fargs > 1 and table.concat(args.fargs, " ", 2) or nil
    require("scroot.export").write(require("scroot.session").current(), path, args.bang)
  end,
  help = M.help,
}

function M.command(args)
  local name = args.args:match("^%S+")
  local ok, err = pcall(function()
    if not name then return M.start() end
    assert(commands[name], "Unknown subcommand: " .. name)
    return commands[name](args)
  end)
  if not ok then vim.notify("Scroot: " .. tostring(err), vim.log.levels.ERROR) end
end

function M.complete(lead, command)
  if command:match("^%s*Scroot!?%s+export%s+") then return vim.fn.getcompletion(lead, "file") end
  local result = {}
  for name in pairs(commands) do if name:sub(1, #lead) == lead then result[#result + 1] = name end end
  table.sort(result)
  return result
end

return M
