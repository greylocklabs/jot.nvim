--- `:checkhealth jot`
local config = require("jot.config")

local M = {}

function M.check()
  vim.health.start("jot.nvim")
  if vim.fn.has("nvim-0.11") == 1 then
    vim.health.ok("Neovim " .. tostring(vim.version()))
  else
    vim.health.error("jot.nvim needs Neovim 0.11 or later")
  end

  local program = config.options.cmd[1]
  if vim.fn.executable(program) ~= 1 then
    vim.health.error(program .. " is not installed", "Install Jot from https://jotwriter.org")
    return
  end
  local version = vim.system({ program, "--version" }, { text = true }):wait()
  vim.health.ok(vim.trim(version.stdout or program))
  local help = vim.system({ program, "--help" }, { text = true }):wait()
  if not (help.stdout or ""):match("\n%s+lsp%s") then
    vim.health.error("this jot has no language server", "Upgrade with: jot upgrade")
    return
  end
  vim.health.ok("jot lsp is there")

  local client = vim.lsp.get_clients({ name = "jot" })[1]
  if not client then
    vim.health.info("jot lsp is not running; it starts when a note in a vault is opened")
  elseif client.root_dir then
    vim.health.ok("serving the vault at " .. client.root_dir)
  end
end

return M
