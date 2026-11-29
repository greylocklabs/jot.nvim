--- The options jot.nvim runs with: its defaults, with what setup() was given on top.
local M = {}

---@class jot.Keys
---@field buffer table<string, string|false>|false Keys in a note, by action
---@field todos table<string, string|false>|false Keys in the to-do list, by action

---@class jot.Options
---@field cmd string[] The language server, as `jot lsp` or a path to a build of it
---@field vault string? The vault for commands run outside one; else the one the app opened last
---@field index string The note `:Jot index` opens, from the vault's root
---@field picker "select"|"quickfix" How lists are shown: vim.ui.select, or the quickfix list
---@field keys jot.Keys|false

---@type jot.Options
M.defaults = {
  cmd = { "jot", "lsp" },
  vault = nil,
  index = "index.md",
  picker = "select",
  keys = {
    buffer = {
      follow = "<CR>",
      back = "<BS>",
      next_link = "<Tab>",
      prev_link = "<S-Tab>",
    },
    todos = {
      enter = "<CR>",
      jump = "gf",
      refresh = "R",
      next_view = "gv",
    },
  },
}

---@type jot.Options
M.options = vim.deepcopy(M.defaults)

---@param opts jot.Options?
function M.apply(opts)
  opts = opts or {}
  local options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts)
  -- `keys = false` turns them all off, and a key set to false leaves just that one off.
  if opts.keys == false then
    options.keys = false
  elseif type(opts.keys) == "table" then
    for _, set in ipairs({ "buffer", "todos" }) do
      if opts.keys[set] == false then
        options.keys[set] = false
      end
    end
  end
  M.options = options
end

return M
