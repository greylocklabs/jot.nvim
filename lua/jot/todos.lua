--- The to-do list: to-dos from every note in one buffer, with the app's views and filters, to
--- tick, change, remove and add to, each in the note it comes from.
local config = require("jot.config")
local lsp = require("jot.lsp")

local M = {}

local ns = vim.api.nvim_create_namespace("jot.todos")

M.views = { "today", "upcoming", "anytime", "all", "done", "cancelled", "inbox" }

--- What each list buffer shows, by buffer: its filter, and its to-dos by their marks.
---@class jot.TodoList
---@field filter table
---@field client vim.lsp.Client?
---@field items table<integer, table> The to-dos by their marks, for where the cursor is
---@field lines string[] The lines as drawn, which a write is compared with
---@field rows table<integer, table> The to-dos as drawn, by their rows from 1

---@type table<integer, jot.TodoList>
local lists = {}

--- Reads `:Jot todos` words: a view, a #tag and a priority, p1 to p4, in any order, and the
--- rest a search, as `jot todos` reads it.
---@param words string?
---@return { view: string, tag: string?, priority: integer?, query: string? }
function M.filter(words)
  local filter = { view = "all" }
  local rest, viewed = {}, false
  local list = vim.split(vim.trim(words or ""), "%s+", { trimempty = true })
  for i, word in ipairs(list) do
    -- One NOT or OR joins to is the search's, as `NOT p1`.
    local joined = list[i - 1] == "NOT" or list[i - 1] == "OR" or list[i + 1] == "OR"
    if vim.tbl_contains(M.views, word) and not viewed and not joined then
      filter.view, viewed = word, true
    elseif word:match("^#") and not filter.tag and not joined then
      filter.tag = word:sub(2)
    elseif word:match("^[pP][1-4]$") and not filter.priority and not joined then
      filter.priority = tonumber(word:sub(2))
    else
      table.insert(rest, word)
    end
  end
  filter.query = #rest > 0 and table.concat(rest, " ") or nil
  return filter
end

---@param filter table
---@param vault string? The vault's folder
---@return string
local function name(filter, vault)
  local parts =
    { "jot://todos/" .. (vault and (vim.fs.basename(vault) .. "/") or "") .. filter.view }
  if filter.tag then
    table.insert(parts, "#" .. filter.tag)
  end
  if filter.priority then
    table.insert(parts, "p" .. filter.priority)
  end
  if filter.query then
    table.insert(parts, filter.query)
  end
  return table.concat(parts, " ")
end

--- The heading a to-do goes under: the day it is due, or its note, as the app groups them.
---@param todo table
---@param view string
---@return string
local function group(todo, view)
  if view == "done" or view == "cancelled" or todo.due == "" then
    return todo.note
  end
  local today = os.date("%Y-%m-%d")
  local day = todo.due:sub(1, 10)
  if day < today then
    return "Overdue"
  elseif day == today then
    return "Today"
  end
  return day
end

--- Draws `buf` again from the server's list.
---@param buf integer
local function render(buf)
  local list = lists[buf]
  local todos = lsp.run(lsp.named("jot.todos", "jot.tasks", list.client), {
    view = list.filter.view,
    tag = list.filter.tag,
    priority = list.filter.priority,
    query = list.filter.query,
  }, list.client) or {}
  local lines, marks, last = {}, {}, nil
  for _, todo in ipairs(todos) do
    local heading = group(todo, list.filter.view)
    if heading ~= last then
      if last then
        table.insert(lines, "")
      end
      table.insert(lines, "## " .. heading)
      last = heading
    end
    local box = todo.cancelled and "- [-] " or todo.done and "- [x] " or "- [ ] "
    table.insert(lines, box .. todo.text)
    marks[#lines] = todo
  end
  if #todos == 0 then
    lines = { "Nothing to do here." }
  end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  list.lines, list.rows, list.items = lines, marks, {}
  for row, todo in pairs(marks) do
    local id = vim.api.nvim_buf_set_extmark(buf, ns, row - 1, 0, {
      virt_text = { { todo.note, "Comment" } },
      virt_text_pos = "eol",
    })
    list.items[id] = todo
  end
  vim.bo[buf].modified = false
end

--- The to-do on the cursor's line, if the list gave it.
---@param buf integer
---@return table?
local function item_here(buf)
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  local found = vim.api.nvim_buf_get_extmarks(buf, ns, { row, 0 }, { row, -1 }, {})
  for _, mark in ipairs(found) do
    return lists[buf].items[mark[1]]
  end
end

--- Applies `edit` from the server and saves the notes it changed, but for any that already had
--- changes of their own, which are left for their owner to save.
---@param edit table
---@param client vim.lsp.Client?
local function apply(edit, client)
  local uris = {}
  for _, change in ipairs(edit.documentChanges or {}) do
    local uri = change.uri or (change.textDocument and change.textDocument.uri)
    if uri then
      uris[uri] = true
    end
  end
  for uri in pairs(edit.changes or {}) do
    uris[uri] = true
  end
  local busy = {}
  for uri in pairs(uris) do
    local buf = vim.uri_to_bufnr(uri)
    busy[uri] = vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified
  end
  vim.lsp.util.apply_workspace_edit(edit, client and client.offset_encoding or "utf-16")
  for uri in pairs(uris) do
    local buf = vim.uri_to_bufnr(uri)
    if busy[uri] then
      vim.notify(
        "jot: " .. vim.uri_to_fname(uri) .. " had changes of its own; save it to keep both"
      )
    elseif vim.api.nvim_buf_is_loaded(buf) then
      vim.api.nvim_buf_call(buf, function()
        vim.cmd("silent update")
      end)
      -- A note made here, as a new inbox, may have no server of its own yet to say it was saved.
      if client then
        client:notify("textDocument/didSave", { textDocument = { uri = uri } })
      end
    end
  end
end

--- Writes the list's changes to the notes they come from: changed words and boxes, removed
--- lines, and new `- [ ]` lines, which go to the inbox.
---@param buf integer
local function write(buf)
  local list = lists[buf]
  local now = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local changes, added = {}, {}
  local cancelling = false

  --- A line as edited where `todo` was drawn: what changed in it, or its removal.
  local function edited(todo, line)
    local box, words = line:match("^%s*[-*+] %[(.)%]%s+(.-)%s*$")
    if not box or words == "" then
      table.insert(changes, { uri = todo.uri, line = todo.line, text = todo.text, remove = true })
      return
    end
    local change = { uri = todo.uri, line = todo.line, text = todo.text }
    if words ~= todo.text then
      change.words = words
    end
    -- Against the box as drawn: [ ] opens it, [x] ticks it, and any other box is kept as it
    -- was, as the list cannot cancel one; a cancelled to-do is told by its mark, not `done`.
    local drawn = todo.cancelled and "-" or todo.done and "x" or " "
    box = box:lower()
    if box ~= drawn and (box == " " or box == "x") then
      change.done = box == "x"
    elseif box == "-" and drawn ~= "-" then
      cancelling = true
    end
    if change.words or change.done ~= nil then
      table.insert(changes, change)
    end
  end
  --- A line that was not drawn as a to-do: a new one, when it is one.
  local function new(line)
    local words = line:match("^%s*[-*+] %[ %]%s+(.-)%s*$")
    if words and words ~= "" then
      table.insert(added, words)
    end
  end

  -- What was drawn and what is there now, compared by line, so a line changed in any way is
  -- still the to-do it was.
  local diff = vim.text and vim.text.diff or vim.diff
  local hunks = diff(
    table.concat(list.lines, "\n") .. "\n",
    table.concat(now, "\n") .. "\n",
    { result_type = "indices" }
  )
  for _, hunk in ipairs(hunks) do
    local from, was, to, is = hunk[1], hunk[2], hunk[3], hunk[4]
    for i = 0, math.max(was, is) - 1 do
      local todo = i < was and list.rows[from + i] or nil
      local line = i < is and now[to + i] or nil
      if todo and line then
        edited(todo, line)
      elseif todo then
        table.insert(changes, { uri = todo.uri, line = todo.line, text = todo.text, remove = true })
      elseif line then
        new(line)
      end
    end
  end
  if cancelling then
    vim.notify("jot: cancel a to-do in its note; the list keeps its box", vim.log.levels.WARN)
  end
  if #changes == 0 and #added == 0 then
    vim.bo[buf].modified = false
    return
  end
  local result = lsp.run(
    lsp.named("jot.todos.apply", "jot.tasks.apply", list.client),
    { changes = changes, add = added },
    list.client
  )
  if not result then
    return
  end
  apply(result.edit, list.client)
  if #result.missed > 0 then
    vim.notify(
      ("jot: %d to-do(s) changed in their notes since the list was made, and were left alone"):format(
        #result.missed
      ),
      vim.log.levels.WARN
    )
  end
  render(buf)
end

--- Ticks the to-do under the cursor in its note, or, while the list has changes of its own,
--- just its box, to be written with them.
---@param buf integer
function M.toggle(buf)
  local line = vim.api.nvim_get_current_line()
  if not line:match("^%s*[-*+] %[.%]") then
    return
  end
  local todo = item_here(buf)
  if vim.bo[buf].modified or not todo then
    local box = line:match("^%s*[-*+] %[(.)%]")
    local flipped = line:gsub("%[.%]", box == " " and "[x]" or "[ ]", 1)
    vim.api.nvim_set_current_line(flipped)
    return
  end
  local result = lsp.run("jot.toggle", {
    textDocument = { uri = todo.uri },
    position = { line = todo.line, character = 0 },
    text = todo.text,
  }, lists[buf].client)
  if result == nil or result == vim.NIL then
    vim.notify("jot: that to-do changed in its note; the list is drawn again", vim.log.levels.WARN)
  else
    apply(result.edit, lists[buf].client)
  end
  local cursor = vim.api.nvim_win_get_cursor(0)
  render(buf)
  pcall(vim.api.nvim_win_set_cursor, 0, cursor)
end

--- Opens the note of the to-do under the cursor, at its line.
---@param buf integer
function M.jump(buf)
  local todo = item_here(buf)
  if todo then
    require("jot.notes").open(todo.uri, todo.line)
  end
end

--- Draws the list again, unless it has changes not yet written.
---@param buf integer
function M.refresh(buf)
  if vim.bo[buf].modified then
    vim.notify("jot: write the list first, or :edit! to drop its changes", vim.log.levels.WARN)
    return
  end
  render(buf)
end

--- Shows the next view, keeping the tag and priority.
---@param buf integer
function M.next_view(buf)
  if vim.bo[buf].modified then
    vim.notify("jot: write the list first, or :edit! to drop its changes", vim.log.levels.WARN)
    return
  end
  local filter = vim.deepcopy(lists[buf].filter)
  local at = vim.fn.index(M.views, filter.view) + 1
  filter.view = M.views[at % #M.views + 1]
  -- An older Jot has no Cancelled view, so it is passed over.
  local client = lists[buf].client
  if filter.view == "cancelled" and client and lsp.named("jot.todos", "", client) == "" then
    at = vim.fn.index(M.views, filter.view) + 1
    filter.view = M.views[at % #M.views + 1]
  end
  M.open(filter, client)
end

--- <CR>: ticks the to-do whose box is under the cursor, or else opens its note.
---@param buf integer
function M.enter(buf)
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  local _, close = vim.api.nvim_get_current_line():find("^%s*[-*+] %[.%]")
  if close and col <= close then
    M.toggle(buf)
  else
    M.jump(buf)
  end
end

local actions = {
  enter = { run = M.enter, desc = "Tick the to-do on its box, or open its note" },
  toggle = { run = M.toggle, desc = "Tick or untick the to-do" },
  jump = { run = M.jump, desc = "Open the to-do's note" },
  refresh = { run = M.refresh, desc = "Draw the list again" },
  next_view = { run = M.next_view, desc = "Next view" },
}

--- Opens the to-do list with `filter`, or the words `:Jot todos` was given, from the vault of
--- `client`, else the one the current note is in.
---@param filter table|string|nil
---@param client vim.lsp.Client?
function M.open(filter, client)
  if type(filter) ~= "table" then
    filter = M.filter(filter)
  end
  -- The vault's server: the note's own, else the one jot.nvim would start; the list keeps it.
  client = client or lsp.client()
  -- An older Jot ignores a search, and would list every to-do as if it had found them.
  -- Without a server, render says why, as it cannot start.
  if filter.query and client and lsp.named("jot.todos", "", client) == "" then
    vim.notify("jot: searching to-dos needs Jot 0.9 or later", vim.log.levels.WARN)
    return
  end
  -- Nor does it know the Cancelled view, and would list other to-dos under its name.
  if filter.view == "cancelled" and client and lsp.named("jot.todos", "", client) == "" then
    vim.notify("jot: the cancelled view needs Jot 0.9 or later", vim.log.levels.WARN)
    return
  end
  local bufname = name(filter, client and client.root_dir)
  -- By its whole name: bufnr() reads a pattern, so `all` would find `all tent`.
  local buf = -1
  for _, each in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_get_name(each) == bufname then
      buf = each
    end
  end
  if buf == -1 then
    buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, bufname)
    vim.bo[buf].buftype = "acwrite"
    vim.bo[buf].swapfile = false
    vim.bo[buf].filetype = "jot-todos"
    vim.bo[buf].syntax = "markdown"
    lists[buf] = { filter = filter, items = {}, client = client }
    vim.b[buf].jot_client = client and client.id
    vim.api.nvim_create_autocmd("BufWriteCmd", {
      buffer = buf,
      callback = function()
        write(buf)
      end,
    })
    vim.api.nvim_create_autocmd("BufWipeout", {
      buffer = buf,
      callback = function()
        lists[buf] = nil
      end,
    })
    local keys = config.options.keys and config.options.keys.todos
    for action, lhs in pairs(keys or {}) do
      if lhs and actions[action] then
        vim.keymap.set("n", lhs, function()
          actions[action].run(buf)
        end, { buffer = buf, desc = "Jot: " .. actions[action].desc })
      end
    end
  end
  vim.api.nvim_set_current_buf(buf)
  if not vim.bo[buf].modified then
    render(buf)
  end
end

return M
