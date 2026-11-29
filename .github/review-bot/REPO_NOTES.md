# Repo notes - jot.nvim

Facts the review bot cannot infer from one pass over the diff. The philosophy, the finding
categories, the workflow, the scoring and the output format live in the bot's base prompt; this
file only refines them for this repo.

## The stack

jot.nvim is a Neovim plugin in Lua, for Neovim 0.11 and later. It runs on `jot lsp`, the language
server in the `jot` CLI from [Jot](https://github.com/greylocklabs/jot), and on `jot` commands that
answer in JSON. It does not read or index the vault itself: Jot does, so Neovim and the app agree.

| Part     | What it is                                                    | Where          |
| -------- | ------------------------------------------------------------- | -------------- |
| Plugin   | The `:Jot` command, `<Plug>` mappings and lazy setup.         | `plugin/`      |
| Modules  | Config, the language server, notes, to-dos, pickers, health.  | `lua/jot/`     |
| Help     | `:help jot`, which must match the README and the code.        | `doc/jot.txt`  |
| Tests    | Headless Neovim, `nvim --headless --clean -l tests/run.lua`.  | `tests/`       |

## What CI already covers, so never mention it

On every PR: `stylua --check`, `selene`, and the tests on Neovim stable and 0.11.0. Formatting,
lint rules and Lua syntax are not your findings.

## What CI cannot cover, so it is yours

- **The user's notes.** A to-do list or note edited here is written back through Jot's commands;
  check that a change cannot drop, duplicate or rewrite text the user did not touch, and that a
  failed command leaves the buffer and the files as they were.
- **Keys.** jot.nvim binds no keys outside note buffers. A global mapping, or one that shadows a
  Neovim default outside a note, is a finding.
- **Surface drift.** A command, option or mapping changed in the code must change in
  `doc/jot.txt`, the README and the tests together.
- **Versions.** Nothing newer than Neovim 0.11's API, unless guarded.
- **Jot's version.** A call to a `jot` command or option that older releases lack should fail with a
  clear message, not a Lua error.

## Coverage

New or changed behavior needs a case in `tests/run.lua`; one that needs `jot lsp` is marked so and
skipped without it.
