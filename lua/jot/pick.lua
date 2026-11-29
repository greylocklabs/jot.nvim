--- Showing a list to choose from: through vim.ui.select, which pickers such as Telescope,
--- fzf-lua, snacks and mini.pick can take over, or as the quickfix list.
local config = require("jot.config")

local M = {}

---@class jot.Item
---@field uri string?
---@field line integer? From 0

---@param items jot.Item[]
---@param opts { prompt: string, format: fun(item: jot.Item): string, choose: fun(item: jot.Item) }
function M.pick(items, opts)
  if #items == 0 then
    vim.notify("jot: " .. opts.prompt:lower() .. ": nothing found", vim.log.levels.INFO)
    return
  end
  if config.options.picker == "quickfix" and items[1].uri then
    local list = {}
    for _, item in ipairs(items) do
      table.insert(list, {
        filename = vim.uri_to_fname(item.uri),
        lnum = (item.line or 0) + 1,
        text = opts.format(item),
      })
    end
    vim.fn.setqflist({}, " ", { title = "Jot: " .. opts.prompt, items = list })
    vim.cmd.copen()
    return
  end
  vim.ui.select(
    items,
    { prompt = opts.prompt, format_item = opts.format, kind = "jot" },
    function(item)
      if item then
        opts.choose(item)
      end
    end
  )
end

return M
