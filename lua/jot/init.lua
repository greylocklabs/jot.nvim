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

--- The note open, by its path in the vault, or nothing when it is not one.
---@param vault string?
---@return string?
local function current(vault)
  local here = vim.api.nvim_buf_get_name(0)
  if vault and here:sub(1, #vault + 1) == vault .. "/" then
    return here:sub(#vault + 2)
  end
  return nil
end

--- Makes a note called `title`, asked for when not given, in the notebook of the one open, or
--- in the one it names, as `Recipes/Pancakes`.
---@param title string?
function M.new(title)
  local function make(name)
    if not name or vim.trim(name) == "" then
      return
    end
    local folder = ""
    if name:find("/", 1, true) then
      folder, name = vim.trim(vim.fs.dirname(name)), vim.fs.basename(name)
    else
      local note = current(root())
      folder = note and vim.fs.dirname(note) or ""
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

--- The to-do list, as a buffer to tick, change, remove and add to: the to-dos in a view,
--- today, upcoming, anytime, all (the default) or done, with a #tag and a priority, p1 to p4.
---@param words string?
function M.todos(words)
  require("jot.todos").open(words)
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

--- Moves the note open to the vault's trash, where the app, or `jot trash restore`, brings it
--- back.
function M.delete()
  local vault = root()
  local note = current(vault)
  if not note then
    vim.notify("jot: this is not a note in the vault", vim.log.levels.WARN)
    return
  end
  if lsp.named("jot.trash", "") == "" then
    vim.notify("jot: deleting needs Jot 0.9 or later", vim.log.levels.WARN)
    return
  end
  local buf = vim.api.nvim_get_current_buf()
  if lsp.run("jot.trash", { uri = vim.uri_from_bufnr(buf) }) then
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.notify("jot: " .. note .. " is in the trash; jot trash restore brings it back")
  end
end

--- Renames the notebook of the note open to `name`, asked for when not given, with every link
--- into it. Notes it moves or rewrites that are open are read again.
---@param name string?
function M.rename_notebook(name)
  local vault = root()
  local note = current(vault)
  local folder = note and vim.fs.dirname(note)
  if not folder or folder == "." then
    vim.notify("jot: this note is in no notebook", vim.log.levels.WARN)
    return
  end
  if lsp.named("jot.renameNotebook", "") == "" then
    vim.notify("jot: renaming notebooks needs Jot 0.9 or later", vim.log.levels.WARN)
    return
  end
  local function rename(to)
    if not to or vim.trim(to) == "" then
      return
    end
    -- The vault's notes are saved first, as the rename rewrites them on disk; one that will not
    -- save stops it, so no edits are lost.
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      local file = vim.api.nvim_buf_get_name(buf)
      if vim.bo[buf].modified and file:sub(1, #vault + 1) == vault .. "/" then
        pcall(vim.api.nvim_buf_call, buf, function()
          vim.cmd("silent write")
        end)
        if vim.bo[buf].modified then
          vim.notify("jot: save " .. file:sub(#vault + 2) .. " first", vim.log.levels.WARN)
          return
        end
      end
    end
    local done = lsp.run("jot.renameNotebook", { path = folder, name = vim.trim(to) })
    if not done then
      return
    end
    -- Each note open in it follows to its new path; one whose new path is open already, saved
    -- as it was, is let go.
    local from = vault .. "/" .. folder .. "/"
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      local file = vim.api.nvim_buf_get_name(buf)
      if file:sub(1, #from) == from then
        local moved = vault .. "/" .. done.path .. "/" .. file:sub(#from + 1)
        if pcall(vim.api.nvim_buf_set_name, buf, moved) then
          vim.api.nvim_buf_call(buf, function()
            vim.cmd("silent! edit!")
          end)
        else
          pcall(vim.api.nvim_buf_delete, buf, {})
        end
      end
    end
    vim.cmd("silent! checktime")
  end
  if name and name ~= "" then
    rename(name)
  else
    vim.ui.input(
      { prompt = "Rename " .. folder .. " to: ", default = vim.fs.basename(folder) },
      rename
    )
  end
end

--- Runs `jot <command>` for the vault with `words`, and gives what it printed, or nothing after
--- saying why not.
---@param command string[] As { "ls", "--json" }
---@param words string?
---@return string?
local function jot(command, words)
  local vault = root()
  if not vault then
    return nil
  end
  local args = vim.list_extend({ program() }, command)
  vim.list_extend(args, { "--vault", vault })
  if words and words ~= "" then
    table.insert(args, words)
  end
  local ok, done = pcall(function()
    return vim.system(args, { text = true }):wait(10000)
  end)
  if not ok or done.code ~= 0 then
    local said = ok and vim.trim(done.stderr ~= "" and done.stderr or done.stdout) or done
    vim.notify("jot: " .. tostring(said), vim.log.levels.ERROR)
    return nil
  end
  return done.stdout
end

--- Adds a to-do to the inbox from `words` as you would say them, asked for when not given:
--- `call Soren tomorrow 3pm p1 #calls`.
---@param words string?
function M.add(words)
  local function add(said)
    if not said or vim.trim(said) == "" then
      return
    end
    local out = jot({ "add", "--json" }, said)
    local added = out and vim.json.decode(out)
    if added then
      local due = added.due ~= "" and (", due " .. added.due) or ""
      vim.notify("jot: added " .. added.title .. due, vim.log.levels.INFO)
    end
  end
  if words and words ~= "" then
    add(words)
  else
    vim.ui.input({ prompt = "Add to-do: " }, add)
  end
end

--- The notes in `notebook`, or all of them, by title, to open one.
---@param notebook string?
function M.ls(notebook)
  local vault = root()
  local out = jot({ "ls", "--order", "title", "--json" }, notebook)
  if not vault or not out then
    return
  end
  local list = vim.json.decode(out)
  for _, note in ipairs(list) do
    note.uri = vim.uri_from_fname(vault .. "/" .. note.path)
  end
  pick.pick(list, {
    prompt = notebook and notebook ~= "" and notebook or "Notes",
    format = note_label,
    choose = open,
  })
end

--- The vault, its notes and what is left to do.
function M.status()
  local out = jot({ "status" })
  if out then
    vim.notify(vim.trim(out), vim.log.levels.INFO)
  end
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
  add = M.add,
  ls = M.ls,
  status = M.status,
  delete = M.delete,
  rename_notebook = M.rename_notebook,
}

return M
