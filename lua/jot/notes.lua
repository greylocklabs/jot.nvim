--- Moving between notes: following and making links, going back, and ticking to-dos.
local lsp = require("jot.lsp")

local M = {}

--- Opens the note at `uri`, at `line` from 0, remembering where this window was for back().
---@param uri string
---@param line integer?
---@param remember boolean?
function M.open(uri, line, remember)
  if remember ~= false and vim.api.nvim_buf_get_name(0) ~= "" then
    local back = vim.w.jot_back or {}
    table.insert(
      back,
      { file = vim.api.nvim_buf_get_name(0), cursor = vim.api.nvim_win_get_cursor(0) }
    )
    vim.w.jot_back = back
  end
  vim.cmd.edit(vim.fn.fnameescape(vim.uri_to_fname(uri)))
  if line then
    local last = vim.api.nvim_buf_line_count(0)
    vim.api.nvim_win_set_cursor(0, { math.min(line + 1, last), 0 })
  end
end

--- Goes back to where this window was before it last followed a link.
function M.back()
  local back = vim.w.jot_back or {}
  local last = table.remove(back)
  vim.w.jot_back = back
  if not last then
    vim.notify("jot: nowhere to go back to", vim.log.levels.INFO)
    return
  end
  vim.cmd.edit(vim.fn.fnameescape(last.file))
  pcall(vim.api.nvim_win_set_cursor, 0, last.cursor)
end

--- A link's target for `title`, as Jot writes it: a note beside this one, spaces as %20.
---@param title string
---@return string
local function target_for(title)
  local name = title:gsub("[/\\:]", " "):gsub("%s+", " ")
  name = vim.trim(name)
  return (name:gsub("%%", "%%25"):gsub("#", "%%23"):gsub("%?", "%%3F"):gsub(" ", "%%20")) .. ".md"
end

--- The selection in visual mode, as `{ row, start col, end col }` from 0, on one line.
---@return integer?, integer?, integer?
local function selection()
  local from = vim.fn.getpos("v")
  local to = vim.fn.getpos(".")
  if from[2] ~= to[2] then
    return nil
  end
  local first, last = math.min(from[3], to[3]), math.max(from[3], to[3])
  local line = vim.api.nvim_get_current_line()
  -- The last character may take more than one byte.
  local width = vim.str_utf_end(line, last)
  return from[2] - 1, first - 1, last + width
end

--- Makes the selection, or else the word under the cursor, a link to a note of that name.
function M.make_link()
  local row, from, to
  if vim.fn.mode():match("^[vV]") then
    row, from, to = selection()
    vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
    if not row then
      vim.notify("jot: a link is made from words on one line", vim.log.levels.WARN)
      return
    end
  else
    local line = vim.api.nvim_get_current_line()
    local col = vim.api.nvim_win_get_cursor(0)[2]
    if not line:sub(col + 1, col + 1):match("%S") then
      return
    end
    from = col
    while from > 0 and line:sub(from, from):match("%S") do
      from = from - 1
    end
    to = col
    while to < #line and line:sub(to + 1, to + 1):match("%S") do
      to = to + 1
    end
    -- Punctuation around the word stays outside the link, as in vimwiki.
    while to > from + 1 and line:sub(to, to):match("[%.,;:!%?%)%]\"']") do
      to = to - 1
    end
    while from + 1 < to and line:sub(from + 1, from + 1):match("[%(%[\"']") do
      from = from + 1
    end
    row = vim.api.nvim_win_get_cursor(0)[1] - 1
  end
  local words = vim.api.nvim_buf_get_text(0, row, from, row, to, {})[1]
  local link = "[" .. words .. "](" .. target_for(words) .. ")"
  vim.api.nvim_buf_set_text(0, row, from, row, to, { link })
  vim.api.nvim_win_set_cursor(0, { row + 1, from })
end

--- Follows the link under the cursor: to its note, made when it is not there yet, or a page or
--- file in its own program. Gives whether there was a link.
---@return boolean
function M.follow()
  local result = lsp.run("jot.follow", lsp.here())
  if result == nil or result == vim.NIL then
    return false
  end
  if result.url then
    vim.ui.open(result.url)
  else
    -- What the link changed is saved first, as the note it leads to may be new.
    if vim.bo.modified then
      vim.cmd.update()
    end
    M.open(result.uri, result.line)
  end
  return true
end

--- Whether the cursor is on a to-do's box, as `- [ ]`.
---@return boolean
function M.on_box()
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  local open, close = line:find("^%s*[-*+] %[.%]")
  if not open then
    open, close = line:find("^%s*%d+[.)] %[.%]")
  end
  return open ~= nil and col >= close - 2 and col <= close
end

--- Ticks or unticks the to-do on the cursor's line, and its parents as their own to-dos are.
function M.toggle()
  local client = lsp.client()
  local result = lsp.run("jot.toggle", lsp.here())
  if result == nil or result == vim.NIL then
    vim.notify("jot: no to-do on this line", vim.log.levels.INFO)
    return
  end
  vim.lsp.util.apply_workspace_edit(result.edit, client and client.offset_encoding or "utf-16")
end

--- <CR>: ticks the to-do whose box is under the cursor, follows a link, or makes one.
function M.enter()
  local visual = vim.fn.mode():match("^[vV]") ~= nil
  if not visual and M.on_box() then
    M.toggle()
  elseif visual or not M.follow() then
    M.make_link()
  end
end

local link_pattern = [=[\[[^\]]*\](]=]

function M.next_link()
  vim.fn.search(link_pattern, "w")
end

function M.prev_link()
  vim.fn.search(link_pattern, "bw")
end

return M
