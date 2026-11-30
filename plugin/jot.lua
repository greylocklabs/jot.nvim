-- jot.nvim: commands, <Plug> mappings, and the language server for notes in a Jot vault.
if vim.g.loaded_jot then
  return
end
vim.g.loaded_jot = true

if vim.fn.has("nvim-0.11") ~= 1 then
  vim.notify("jot.nvim needs Neovim 0.11 or later", vim.log.levels.ERROR)
  return
end

require("jot.lsp").register()

vim.api.nvim_create_autocmd("LspAttach", {
  group = vim.api.nvim_create_augroup("jot", { clear = true }),
  callback = function(event)
    local client = vim.lsp.get_client_by_id(event.data.client_id)
    if client and client.name == "jot" then
      require("jot.keys").attach(event.buf)
    end
  end,
})

-- Subcommands that take words, as `:Jot search ferry` or `:Jot new Big idea`.
local takes_words = {
  new = true,
  search = true,
  rename = true,
  todos = true,
  tags = true,
  add = true,
  ls = true,
  rename_notebook = true,
}

vim.api.nvim_create_user_command("Jot", function(command)
  local name = command.fargs[1]
  local run = require("jot").commands[name]
  if not run then
    vim.notify("jot: no :Jot " .. (name or "") .. "; see :help :Jot", vim.log.levels.ERROR)
    return
  end
  if takes_words[name] then
    run(table.concat(command.fargs, " ", 2))
  else
    run()
  end
end, {
  nargs = "+",
  range = true,
  desc = "Jot notes",
  complete = function(typed, line)
    local words = vim.split(line, "%s+", { trimempty = true })
    local starting = #words == 1 or (#words == 2 and not line:match("%s$"))
    if starting then
      local names = vim.tbl_keys(require("jot").commands)
      table.sort(names)
      return vim.tbl_filter(function(name)
        return name:find(typed, 1, true) == 1
      end, names)
    end
    if words[2] == "todos" then
      local choices = {
        "today",
        "upcoming",
        "anytime",
        "all",
        "done",
        "cancelled",
        "inbox",
        "p1",
        "p2",
        "p3",
        "p4",
      }
      -- Tags only once one is begun, as asking for them may start the server.
      if typed:match("^#") then
        choices = {}
        for _, each in ipairs(require("jot.lsp").run("jot.tags") or {}) do
          table.insert(choices, "#" .. each.tag)
        end
      end
      return vim.tbl_filter(function(word)
        return word:find(typed, 1, true) == 1
      end, choices)
    end
    return {}
  end,
})

-- Every command as a <Plug> mapping, as <Plug>(jot-find), for keys of the user's own.
for name in pairs(require("jot").commands) do
  vim.keymap.set("n", "<Plug>(jot-" .. name:gsub("_", "-") .. ")", function()
    require("jot").commands[name]()
  end, { desc = "Jot: " .. name })
end
