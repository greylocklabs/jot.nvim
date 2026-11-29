--- The `jot lsp` client: started for notes in a vault, and asked for what the commands need.
local config = require("jot.config")

local M = {}

M.name = "jot"

--- Tells Neovim how to start `jot lsp`, for Markdown inside a folder with a `.jot` folder.
function M.register()
  vim.lsp.config(M.name, {
    cmd = config.options.cmd,
    filetypes = { "markdown" },
    root_markers = { ".jot" },
  })
  vim.lsp.enable(M.name)
end

--- The client serving `buf`, else any running, else one started for the configured vault, or
--- the app's when none is set.
---@param buf integer?
---@return vim.lsp.Client?
function M.client(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local attached = vim.lsp.get_clients({ bufnr = buf, name = M.name })[1]
  if attached then
    return attached
  end
  local running = vim.lsp.get_clients({ name = M.name })[1]
  if running then
    return running
  end
  local root = config.options.vault and vim.fs.normalize(config.options.vault) or vim.fn.getcwd()
  local id = vim.lsp.start({
    name = M.name,
    cmd = config.options.cmd,
    root_dir = root,
  }, { attach = false })
  if not id then
    return nil
  end
  local client = vim.lsp.get_client_by_id(id)
  vim.wait(5000, function()
    return client ~= nil and client.initialized
  end, 20)
  return client
end

--- Runs one of the server's commands, and gives its result, or nothing after saying why not.
---@param name string As `jot.daily`
---@param arguments table?
---@return any
function M.run(name, arguments)
  local client = M.client()
  if not client then
    vim.notify(
      "jot: could not start " .. table.concat(config.options.cmd, " "),
      vim.log.levels.ERROR
    )
    return nil
  end
  local reply = client:request_sync("workspace/executeCommand", {
    command = name,
    arguments = { arguments or vim.empty_dict() },
  }, 10000)
  if not reply then
    vim.notify("jot: " .. name .. " took too long", vim.log.levels.ERROR)
    return nil
  end
  if reply.err then
    vim.notify("jot: " .. reply.err.message, vim.log.levels.ERROR)
    return nil
  end
  return reply.result
end

--- Where the cursor is, as the server reads a place.
---@return table
function M.here()
  local client = M.client()
  return vim.lsp.util.make_position_params(0, client and client.offset_encoding or "utf-16")
end

return M
