-- Runs jot.nvim's tests in a headless Neovim: nvim --headless --clean -l tests/run.lua
-- Those that need `jot lsp` use $JOT, else `jot` on the PATH, and are skipped without one.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)

local temp = vim.fn.tempname()
vim.fn.mkdir(temp, "p")
-- The app's settings and the index are kept here, never in the real folders.
for _, name in ipairs({ "XDG_CACHE_HOME", "XDG_CONFIG_HOME", "XDG_STATE_HOME" }) do
  vim.env[name] = temp .. "/" .. name
end
local jot = vim.env.JOT or "jot"
local help = vim.fn.executable(jot) == 1 and vim.system({ jot, "--help" }, { text = true }):wait()
local has_lsp = help and (help.stdout or ""):match("\n%s+lsp%s") ~= nil

local failed, passed, skipped = 0, 0, 0
local tests = {}

local function test(name, run, opts)
  table.insert(tests, { name = name, run = run, lsp = opts and opts.lsp })
end

local function eq(got, want, what)
  if not vim.deep_equal(got, want) then
    error(("%s: got %s, want %s"):format(what or "value", vim.inspect(got), vim.inspect(want)), 2)
  end
end

--- A fresh copy of the test vault, with Neovim in it.
local function vault()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.system({ "cp", "-r", root .. "/tests/vault/.", dir }):wait()
  vim.cmd("silent! %bwipeout!")
  vim.cmd.cd(dir)
  return dir
end

--- Opens `path` in the vault and waits for the server.
local function edit(dir, path)
  vim.cmd.edit(dir .. "/" .. path)
  local ok = vim.wait(10000, function()
    local client = vim.lsp.get_clients({ bufnr = 0, name = "jot" })[1]
    return client ~= nil and client.initialized
  end, 20)
  assert(ok, "jot lsp did not start")
end

local function keys(typed)
  vim.api.nvim_feedkeys(vim.keycode(typed), "xt", false)
end

local function line(n)
  return vim.api.nvim_buf_get_lines(0, n - 1, n, false)[1]
end

-- `nvim -l` loads no plugins, so this one is loaded as Neovim would at startup.
vim.cmd.runtime("plugin/jot.lua")
require("jot").setup({ cmd = { jot, "lsp" } })

test("completes :Jot subcommands and to-do views", function()
  eq(vim.fn.getcompletion("Jot to", "cmdline"), { "today", "todos", "toggle", "tomorrow" })
  eq(vim.fn.getcompletion("Jot todos up", "cmdline"), { "upcoming" })
  eq(vim.fn.getcompletion("Jot todos in", "cmdline"), { "inbox" })
end)

test("every command has a <Plug> mapping", function()
  for name in pairs(require("jot").commands) do
    assert(vim.fn.maparg("<Plug>(jot-" .. name:gsub("_", "-") .. ")", "n") ~= "", name)
  end
end)

test("turns keys off one at a time, or all", function()
  local config = require("jot.config")
  config.apply({ keys = { buffer = { back = false } } })
  eq(config.options.keys.buffer.back, false)
  eq(config.options.keys.buffer.follow, "<CR>")
  config.apply({ keys = false })
  eq(config.options.keys, false)
  config.apply({ cmd = { jot, "lsp" } })
end)

test("follows a link, and goes back", function()
  local dir = vault()
  edit(dir, "Home.md")
  assert(vim.fn.maparg("<CR>", "n", false, true).buffer == 1, "<CR> is mapped in the note")
  vim.api.nvim_win_set_cursor(0, { 3, 6 })
  keys("<CR>")
  eq(vim.fn.expand("%:t"), "Mara.md", "followed to")
  keys("<BS>")
  eq(vim.fn.expand("%:t"), "Home.md", "back at")
  eq(vim.api.nvim_win_get_cursor(0), { 3, 6 }, "cursor")
end, { lsp = true })

test("makes a link from a word, then its note", function()
  local dir = vault()
  edit(dir, "Home.md")
  vim.api.nvim_win_set_cursor(0, { 3, 33 })
  keys("<CR>")
  eq(line(3), "See [Mara](People/Mara.md) and [ideas](ideas.md).", "linked")
  vim.api.nvim_buf_set_lines(0, 2, 3, false, { "See [Big plans](Big%20plans.md)." })
  vim.api.nvim_win_set_cursor(0, { 3, 6 })
  keys("<CR>")
  eq(vim.fn.expand("%:t"), "Big plans.md", "made and opened")
  assert(vim.uv.fs_stat(dir .. "/Big plans.md"), "the note is on disk")
end, { lsp = true })

test("ticks a to-do on its box, and its parent with it", function()
  local dir = vault()
  edit(dir, "Home.md")
  vim.api.nvim_win_set_cursor(0, { 6, 7 })
  keys("<CR>")
  assert(line(6):match("^    %- %[x%] Tent @done "), line(6))
  assert(line(5):match("^%- %[x%] Pack @done "), line(5))
end, { lsp = true })

test("opens today's note and a new note", function()
  local dir = vault()
  edit(dir, "Home.md")
  vim.cmd("Jot today")
  eq(vim.fn.expand("%:p"), dir .. "/Daily/" .. os.date("%Y-%m-%d") .. ".md", "today")
  vim.cmd("Jot new Fresh idea")
  eq(vim.fn.expand("%:t"), "Fresh idea.md", "new")
end, { lsp = true })

test("links to a note picked from the list", function()
  local dir = vault()
  edit(dir, "Home.md")
  local select = vim.ui.select
  vim.ui.select = function(items, opts, choose)
    for _, item in ipairs(items) do
      if opts.format_item(item):match("^Mara") then
        return choose(item)
      end
    end
  end
  vim.api.nvim_win_set_cursor(0, { 1, 5 })
  vim.cmd("Jot link")
  vim.ui.select = select
  eq(line(1), "# Home[Mara](People/Mara.md)", "inserted")
end, { lsp = true })

--- The text of the note at `path` in `dir`, as saved.
local function saved(dir, path)
  local file = io.open(dir .. "/" .. path)
  if not file then
    return nil
  end
  local text = file:read("*a")
  file:close()
  return text
end

--- The row, from 1, of the first line in the buffer that holds `words`.
local function row_of(words)
  for row, each in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
    if each:find(words, 1, true) then
      return row
    end
  end
end

test("lists to-dos from every note, grouped as the app does", function()
  local dir = vault()
  edit(dir, "Home.md")
  vim.cmd("Jot todos")
  eq(vim.fn.bufname(), "jot://todos/" .. vim.fs.basename(dir) .. "/all", "buffer")
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  assert(vim.tbl_contains(lines, "## Overdue"), vim.inspect(lines))
  assert(vim.tbl_contains(lines, "- [ ] Call Mara @due 2026-01-01"), vim.inspect(lines))
  assert(vim.tbl_contains(lines, "## Home"), vim.inspect(lines))
  assert(
    vim.tbl_contains(lines, "    - [ ] Tent") or vim.tbl_contains(lines, "- [ ] Tent"),
    vim.inspect(lines)
  )
  vim.cmd("Jot todos today")
  eq(vim.fn.bufname(), "jot://todos/" .. vim.fs.basename(dir) .. "/today", "today's")
  assert(row_of("Call Mara") and not row_of("Tent"), "only what is due")
end, { lsp = true })

test("searches to-dos, with a Jot that can", function()
  local dir = vault()
  edit(dir, "Home.md")
  if require("jot.lsp").named("jot.todos", "") == "" then
    -- An older Jot cannot search, so no list is opened rather than every to-do.
    local before = vim.api.nvim_get_current_buf()
    vim.cmd("Jot todos tent")
    eq(vim.api.nvim_get_current_buf(), before, "no list")
    return
  end
  vim.cmd("Jot todos tent")
  assert(row_of("Tent") and not row_of("Call Mara"), "only what the search finds")
  -- The plain list is a list of its own, not the search's.
  local search = vim.api.nvim_get_current_buf()
  vim.cmd("Jot todos")
  assert(vim.api.nvim_get_current_buf() ~= search, "a buffer of its own")
  assert(row_of("Call Mara"), "every to-do")
end, { lsp = true })

test("adds a to-do to the inbox as said", function()
  local dir = vault()
  edit(dir, "Home.md")
  vim.cmd("Jot add call Soren p1")
  assert(saved(dir, "Inbox.md"):find("- [ ] call Soren @p1", 1, true), saved(dir, "Inbox.md"))
end, { lsp = true })

test("says what is in the vault", function()
  local dir = vault()
  edit(dir, "Home.md")
  local notify = vim.notify
  local said
  vim.notify = function(message)
    said = message
  end
  vim.cmd("Jot status")
  vim.notify = notify
  assert(said and said:find("2 notes", 1, true), said)
end, { lsp = true })

test("lists a notebook's notes to open one", function()
  local dir = vault()
  edit(dir, "Home.md")
  local select = vim.ui.select
  local shown
  vim.ui.select = function(items, opts, choose)
    shown = vim.tbl_map(opts.format_item, items)
    choose(items[1])
  end
  vim.cmd("Jot ls People")
  vim.ui.select = select
  eq(shown, { "Mara  People" }, "listed")
  eq(vim.fn.expand("%:p"), dir .. "/People/Mara.md", "opened")
end, { lsp = true })

test("makes a note in the notebook named", function()
  local dir = vault()
  edit(dir, "Home.md")
  vim.cmd("Jot new People/Soren")
  eq(vim.fn.expand("%:p"), dir .. "/People/Soren.md", "made")
end, { lsp = true })

test("deletes a note to the trash, with a Jot that can", function()
  local dir = vault()
  edit(dir, "People/Mara.md")
  if require("jot.lsp").named("jot.trash", "") == "" then
    return
  end
  vim.cmd("Jot delete")
  eq(vim.fn.filereadable(dir .. "/People/Mara.md"), 0, "gone")
  assert(#vim.fn.glob(dir .. "/.jot/trash/**/Mara.md", true, true) > 0, "in the trash")
end, { lsp = true })

test("renames the notebook, with a Jot that can", function()
  local dir = vault()
  edit(dir, "People/Mara.md")
  if require("jot.lsp").named("jot.renameNotebook", "") == "" then
    return
  end
  -- Unsaved edits are saved first, not lost.
  vim.api.nvim_buf_set_lines(0, -1, -1, false, { "Kept." })
  vim.cmd("Jot rename_notebook Cast")
  eq(vim.fn.expand("%:p"), dir .. "/Cast/Mara.md", "the open note follows")
  assert(saved(dir, "Cast/Mara.md"):find("Kept.", 1, true), "edits kept")
  eq(vim.fn.isdirectory(dir .. "/People"), 0, "moved")
  assert(saved(dir, "Home.md"):find("Cast/Mara.md", 1, true), saved(dir, "Home.md"))
end, { lsp = true })

test("lists cancelled to-dos, with a Jot that can", function()
  local dir = vault()
  vim.fn.writefile({ "- [-] Sell the boat @cancelled 2026-11-30" }, dir .. "/Dropped.md")
  edit(dir, "Home.md")
  -- An older Jot is not asked for a view it does not know.
  if require("jot.lsp").named("jot.todos", "") == "" then
    vim.cmd("Jot todos cancelled")
    eq(vim.fn.expand("%:p"), dir .. "/Home.md", "stays on the note")
    return
  end
  vim.cmd("Jot todos cancelled")
  assert(row_of("Sell the boat"), "listed")
  local text =
    vim.api.nvim_buf_get_lines(0, row_of("Sell the boat") - 1, row_of("Sell the boat"), false)[1]
  assert(text:find("[-]", 1, true), text)
end, { lsp = true })

test("keeps a cancelled to-do cancelled when its words change, and opens it on [ ]", function()
  local dir = vault()
  vim.fn.writefile({
    "- [-] Sell the boat @cancelled 2026-11-30",
    "- [-] Paint the shed @cancelled 2026-11-30",
    "- [-] Mend the net @cancelled 2026-11-30",
  }, dir .. "/Dropped.md")
  edit(dir, "Home.md")
  if require("jot.lsp").named("jot.todos", "") == "" then
    return
  end
  vim.cmd("Jot todos cancelled")
  local boat = row_of("Sell the boat")
  local text = vim.api.nvim_buf_get_lines(0, boat - 1, boat, false)[1]
  vim.api.nvim_buf_set_lines(0, boat - 1, boat, false, { (text:gsub("the boat", "the old boat")) })
  local shed = row_of("Paint the shed")
  text = vim.api.nvim_buf_get_lines(0, shed - 1, shed, false)[1]
  vim.api.nvim_buf_set_lines(0, shed - 1, shed, false, { (text:gsub("%[%-%]", "[ ]", 1)) })
  -- A box the list does not know leaves it as it was.
  local net = row_of("Mend the net")
  text = vim.api.nvim_buf_get_lines(0, net - 1, net, false)[1]
  vim.api.nvim_buf_set_lines(0, net - 1, net, false, { (text:gsub("%[%-%]", "[/]", 1)) })
  vim.cmd("write")
  local note = saved(dir, "Dropped.md")
  assert(note:find("- [-] Sell the old boat @cancelled 2026-11-30", 1, true), note)
  assert(note:find("- [ ] Paint the shed", 1, true), note)
  assert(not note:find("Paint the shed @cancelled", 1, true), note)
  assert(note:find("- [-] Mend the net @cancelled 2026-11-30", 1, true), note)
end, { lsp = true })

test("ticks a to-do in its note from the list", function()
  local dir = vault()
  edit(dir, "Home.md")
  vim.cmd("Jot todos")
  vim.api.nvim_win_set_cursor(0, { row_of("Tent"), 3 })
  keys("<CR>")
  assert(saved(dir, "Home.md"):match("%- %[x%] Tent @done "), saved(dir, "Home.md"))
  assert(saved(dir, "Home.md"):match("%- %[x%] Pack @done "), "and its parent")
  assert(not row_of("Tent"), "drawn again without it")
end, { lsp = true })

test("writes the list's changes to their notes, and new ones to the inbox", function()
  local dir = vault()
  edit(dir, "Home.md")
  vim.cmd("Jot todos")
  local call = row_of("Call Mara")
  vim.api.nvim_buf_set_lines(0, call - 1, call, false, { "- [ ] Call Mara back @due 2026-01-01" })
  local pack = row_of("Pack")
  vim.api.nvim_buf_set_lines(0, pack - 1, pack, false, {})
  vim.api.nvim_buf_set_lines(0, -1, -1, false, { "- [ ] Buy rope" })
  vim.cmd("write")
  assert(
    saved(dir, "People/Mara.md"):find("- [ ] Call Mara back @due 2026-01-01", 1, true),
    "words"
  )
  assert(not saved(dir, "Home.md"):find("Pack", 1, true), saved(dir, "Home.md"))
  assert(saved(dir, "Home.md"):find("Tent", 1, true), "the rest stays")
  assert((saved(dir, "Inbox.md") or ""):find("- [ ] Buy rope", 1, true), "inbox")
  eq(vim.bo.modified, false, "written")
  assert(row_of("Buy rope"), "drawn again with it")
end, { lsp = true })

test("keeps a to-do changed with cc in its own note", function()
  local dir = vault()
  edit(dir, "Home.md")
  vim.cmd("Jot todos")
  vim.api.nvim_win_set_cursor(0, { row_of("Call Mara"), 0 })
  keys("cc- [ ] Call Mara soon @due 2026-01-01<Esc>")
  vim.cmd("write")
  assert(saved(dir, "People/Mara.md"):find("- [ ] Call Mara soon @due", 1, true), "changed")
  eq(saved(dir, "Inbox.md"), nil, "nothing added")
end, { lsp = true })

test("lists what waits in the inbox", function()
  local dir = vault()
  edit(dir, "Home.md")
  vim.cmd("Jot todos")
  vim.api.nvim_buf_set_lines(0, -1, -1, false, { "- [ ] Buy rope" })
  vim.cmd("write")
  vim.cmd("Jot todos inbox")
  eq(vim.fn.bufname(), "jot://todos/" .. vim.fs.basename(dir) .. "/inbox", "buffer")
  assert(row_of("Buy rope"), "the new one")
  assert(not row_of("Tent"), "nothing from other notes")
end, { lsp = true })

test("opens a to-do's note at its line", function()
  local dir = vault()
  edit(dir, "Home.md")
  vim.cmd("Jot todos")
  vim.api.nvim_win_set_cursor(0, { row_of("Call Mara"), 0 })
  keys("gf")
  eq(vim.fn.expand("%:p"), dir .. "/People/Mara.md", "note")
  eq(vim.api.nvim_win_get_cursor(0)[1], 7, "line")
end, { lsp = true })

test("reads a view, a tag and a priority in any order", function()
  local todos = require("jot.todos")
  eq(todos.filter("p2 #work upcoming"), { view = "upcoming", tag = "work", priority = 2 })
  eq(todos.filter("inbox"), { view = "inbox" })
  eq(todos.filter(""), { view = "all" })
  -- The rest is a search; a priority NOT or OR joins to is the search's.
  eq(
    todos.filter("today due:..friday NOT tag:home"),
    { view = "today", query = "due:..friday NOT tag:home" }
  )
  eq(todos.filter("NOT p1 #work"), { view = "all", tag = "work", query = "NOT p1" })
end)

test("completes tags for :Jot todos", function()
  local dir = vault()
  vim.fn.writefile({ "# Cast", "", "#cast" }, dir .. "/Cast.md")
  edit(dir, "Home.md")
  local tags = vim.fn.getcompletion("Jot todos #", "cmdline")
  eq(tags, { "#cast" })
end, { lsp = true })

for _, each in ipairs(tests) do
  if each.lsp and not has_lsp then
    skipped = skipped + 1
    print("SKIP " .. each.name .. " (no jot lsp)")
  else
    local ok, err = pcall(each.run)
    if ok then
      passed = passed + 1
      print("PASS " .. each.name)
    else
      failed = failed + 1
      print("FAIL " .. each.name .. ": " .. tostring(err))
    end
  end
end
print(("%d passed, %d failed, %d skipped"):format(passed, failed, skipped))
vim.cmd(failed > 0 and "cquit 1" or "qall!")
