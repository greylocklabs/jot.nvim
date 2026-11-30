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

--- The client for `buf`: the one serving it, or the one a to-do list keeps; else one running
--- for the vault the buffer's file, or the working folder, is in; else one started for the
--- configured vault, or the app's when none is set.
---@param buf integer?
---@return vim.lsp.Client?
function M.client(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local attached = vim.lsp.get_clients({ bufnr = buf, name = M.name })[1]
  if attached then
    return attached
  end
  local kept = vim.b[buf].jot_client and vim.lsp.get_client_by_id(vim.b[buf].jot_client)
  if kept then
    return kept
  end
  local file = vim.api.nvim_buf_get_name(buf)
  local here = (file ~= "" and not file:match("^%a+://")) and file or vim.fn.getcwd()
  for _, running in ipairs(vim.lsp.get_clients({ name = M.name })) do
    local root = running.root_dir
    if root and (here == root or here:sub(1, #root + 1) == root .. "/") then
      return running
    end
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
---@param client vim.lsp.Client? The vault's server; else the one for the current buffer
---@return any
function M.run(name, arguments, client)
  client = client or M.client()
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

--- `name` when the server offers it, else `older`, what a Jot before 0.9 calls it.
---@param name string
---@param older string
---@param client vim.lsp.Client?
---@return string
function M.named(name, older, client)
  client = client or M.client()
  local offered = client
      and vim.tbl_get(client.server_capabilities or {}, "executeCommandProvider", "commands")
    or {}
  return vim.list_contains(offered, name) and name or older
end

--- Where the cursor is, as the server reads a place.
---@return table
function M.here()
  local client = M.client()
  return vim.lsp.util.make_position_params(0, client and client.offset_encoding or "utf-16")
end

return M
