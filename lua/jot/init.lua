--- jot.nvim: notes in a Jot vault, on `jot lsp`.
local config = require("jot.config")
local lsp = require("jot.lsp")
local notes = require("jot.notes")
local pick = require("jot.pick")

local M = {}

--- Sets jot.nvim up with `opts`, over its defaults. Calling it is optional.
---@param opts jot.Options?
function M.setup(opts)
  config.apply(opts)
  lsp.register()
end

---@param item jot.Item
local function open(item)
  notes.open(item.uri, item.line)
end

--- The vault's root, as the server serves it.
---@return string?
local function root()
  local vault = lsp.run("jot.vault")
  return vault and vault.root or nil
end

--- The note `:Jot index` names, made when it is not there yet.
function M.index()
  local vault = root()
  if not vault then
    return
  end
  local path = vim.fs.joinpath(vault, config.options.index)
  if vim.uv.fs_stat(path) then
    notes.open(vim.uri_from_fname(path))
    return
  end
  local name = vim.fn.fnamemodify(config.options.index, ":t:r")
  local folder = vim.fn.fnamemodify(config.options.index, ":h")
  local made = lsp.run("jot.new", { title = name, folder = folder == "." and "" or folder })
  if made then
    notes.open(made.uri)
  end
end

---@param offset integer Days from today
local function day(offset)
  local note = lsp.run("jot.daily", { offset = offset })
  if note then
    notes.open(note.uri)
  end
end

function M.today()
  day(0)
end

function M.yesterday()
  day(-1)
end

function M.tomorrow()
  day(1)
end

function M.diary()
  pick.pick(lsp.run("jot.diary") or {}, {
    prompt = "Diary",
    format = function(item)
      return item.title
    end,
    choose = open,
  })
end

--- Makes a note called `title`, asked for when not given, in the notebook of the one open.
---@param title string?
function M.new(title)
  local function make(name)
    if not name or vim.trim(name) == "" then
      return
    end
    local vault = root()
    local here = vim.api.nvim_buf_get_name(0)
    local folder = ""
    if vault and here:sub(1, #vault + 1) == vault .. "/" then
      folder = vim.fs.dirname(here:sub(#vault + 2))
      folder = folder == "." and "" or folder
    end
    local made = lsp.run("jot.new", { title = name, folder = folder })
    if made then
      notes.open(made.uri)
    end
  end
  if title and title ~= "" then
    make(title)
  else
    vim.ui.input({ prompt = "New note: " }, make)
  end
end

---@param note table
local function note_label(note)
  local folder = vim.fs.dirname(note.path)
  return folder == "." and note.title or (note.title .. "  " .. folder)
end

function M.find()
  pick.pick(lsp.run("jot.notes") or {}, { prompt = "Notes", format = note_label, choose = open })
end

--- Picks a note and puts a link to it at the cursor.
function M.link()
  local from = vim.uri_from_bufnr(0)
  pick.pick(lsp.run("jot.notes", { from = from }) or {}, {
    prompt = "Link to",
    format = note_label,
    choose = function(note)
      local link = "[" .. note.title .. "](" .. (note.link or note.path) .. ")"
      vim.api.nvim_put({ link }, "c", true, true)
    end,
  })
end

--- Searches the vault's notes for `query`, asked for when not given.
---@param query string?
function M.search(query)
  local function search(words)
    if not words or vim.trim(words) == "" then
      return
    end
    pick.pick(lsp.run("jot.search", { query = words }) or {}, {
      prompt = "Search",
      format = function(hit)
        return hit.title .. "  " .. (hit.snippet or ""):gsub("%s+", " ")
      end,
      choose = open,
    })
  end
  if query and query ~= "" then
    search(query)
  else
    vim.ui.input({ prompt = "Search notes: " }, search)
  end
end

M.follow = notes.enter
M.back = notes.back
M.toggle = notes.toggle
M.next_link = notes.next_link
M.prev_link = notes.prev_link

function M.backlinks()
  vim.lsp.buf.references({ includeDeclaration = false })
end

--- The to-dos left in `view`: today, upcoming, anytime, all (the default) or done.
---@param view string?
function M.todos(view)
  pick.pick(lsp.run("jot.tasks", { view = view ~= "" and view or "all" }) or {}, {
    prompt = "To-dos",
    format = function(todo)
      local due = todo.due ~= "" and ("  " .. todo.due) or ""
      return (todo.done and "[x] " or "[ ] ") .. todo.title .. due .. "  " .. todo.note
    end,
    choose = open,
  })
end

--- Every tag, or the notes with `tag`.
---@param tag string?
function M.tags(tag)
  if tag and tag ~= "" then
    pick.pick(lsp.run("jot.tags", { tag = tag }) or {}, {
      prompt = "#" .. tag:gsub("^#", ""),
      format = function(note)
        return note.title
      end,
      choose = open,
    })
    return
  end
  pick.pick(lsp.run("jot.tags") or {}, {
    prompt = "Tags",
    format = function(each)
      return "#" .. each.tag .. "  " .. each.notes
    end,
    choose = function(each)
      M.tags(each.tag)
    end,
  })
end

--- Renames the note, or the one the link under the cursor leads to, with every link to it.
---@param title string?
function M.rename(title)
  vim.lsp.buf.rename(title ~= "" and title or nil)
end

--- The `jot` program beside the server's command.
local function program()
  return config.options.cmd[1]
end

--- Opens the note in the Jot app.
function M.open()
  local vault = root()
  local file = vim.api.nvim_buf_get_name(0)
  if not vault or file:sub(1, #vault + 1) ~= vault .. "/" then
    vim.notify("jot: this is not a note in the vault", vim.log.levels.WARN)
    return
  end
  vim.system({ program(), "open", "--vault", vault, file:sub(#vault + 2) })
end

--- Syncs the vault once, as the app is set to.
function M.sync()
  local vault = root()
  if not vault then
    return
  end
  vim.notify("jot: syncing...", vim.log.levels.INFO)
  vim.system({ program(), "sync", "--vault", vault }, { text = true }, function(done)
    vim.schedule(function()
      local said = vim.trim(done.code == 0 and done.stdout or done.stderr)
      vim.notify(
        "jot: " .. (said ~= "" and said or "synced"),
        done.code == 0 and vim.log.levels.INFO or vim.log.levels.ERROR
      )
    end)
  end)
end

--- `:Jot` subcommands, by name, with what each takes.
M.commands = {
  index = M.index,
  today = M.today,
  yesterday = M.yesterday,
  tomorrow = M.tomorrow,
  diary = M.diary,
  new = M.new,
  find = M.find,
  search = M.search,
  link = M.link,
  follow = M.follow,
  back = M.back,
  backlinks = M.backlinks,
  todos = M.todos,
  toggle = M.toggle,
  tags = M.tags,
  rename = M.rename,
  open = M.open,
  sync = M.sync,
}

return M
