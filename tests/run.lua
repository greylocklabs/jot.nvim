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

test("opens today's note, a new note and the index", function()
  local dir = vault()
  edit(dir, "Home.md")
  vim.cmd("Jot today")
  eq(vim.fn.expand("%:p"), dir .. "/Daily/" .. os.date("%Y-%m-%d") .. ".md", "today")
  vim.cmd("Jot new Fresh idea")
  eq(vim.fn.expand("%:t"), "Fresh idea.md", "new")
  vim.cmd("Jot index")
  eq(vim.fn.expand("%:p"), dir .. "/index.md", "index")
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
