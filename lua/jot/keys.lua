--- The keys a note gets when `jot lsp` attaches to it, as vimwiki gives them.
local config = require("jot.config")

local M = {}

M.actions = {
  follow = {
    modes = { "n", "x" },
    desc = "Follow or make a link, or tick a to-do",
    run = function()
      require("jot.notes").enter()
    end,
  },
  back = {
    modes = { "n" },
    desc = "Back to the note before",
    run = function()
      require("jot.notes").back()
    end,
  },
  next_link = {
    modes = { "n" },
    desc = "Next link",
    run = function()
      require("jot.notes").next_link()
    end,
  },
  prev_link = {
    modes = { "n" },
    desc = "Previous link",
    run = function()
      require("jot.notes").prev_link()
    end,
  },
}

---@param buf integer
function M.attach(buf)
  local keys = config.options.keys
  if not keys or not keys.buffer then
    return
  end
  for name, lhs in pairs(keys.buffer) do
    local action = M.actions[name]
    if action and lhs then
      vim.keymap.set(action.modes, lhs, action.run, { buffer = buf, desc = "Jot: " .. action.desc })
    end
  end
end

return M
