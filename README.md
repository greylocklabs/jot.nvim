# jot.nvim

Notes in a [Jot](https://jotwriter.org) vault, from Neovim: links lead to their notes, backlinks are a key away, and daily notes and to-dos work as they do in vimwiki. It runs on `jot lsp`, the language server that comes with Jot, so Neovim and the app read the vault the same way.

## Install

jot.nvim needs Neovim 0.11 or later and Jot, with `jot lsp`, on the PATH. With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "greylocklabs/jot.nvim",
  ft = "markdown",
  cmd = "Jot",
  keys = {
    { "<leader>jd", "<cmd>Jot today<cr>", desc = "Today's note" },
    { "<leader>jf", "<cmd>Jot find<cr>", desc = "Find a note" },
  },
  opts = {},
}
```

It needs no setup: opening a Markdown file in a vault starts the server. `:checkhealth jot` says whether all is in place.

## Use

In a note, `<CR>` follows a link, makes one from the word under the cursor, or ticks the to-do whose box it is on; `<BS>` goes back, and `<Tab>` and `<S-Tab>` move between links. Neovim's own keys for a language server work too: `K`, `gd`, `grr` for backlinks, `grn` to rename and `gO` for headings.

Everything else is a `:Jot` command: `today`, `yesterday`, `tomorrow`, `diary`, `new`, `find`, `search`, `link`, `backlinks`, `todos`, `toggle`, `tags`, `rename`, `open`, `sync`, `add`, `ls`, `status`, `delete` and `rename_notebook`. jot.nvim binds no keys outside notes; each command is a `<Plug>` mapping, as `<Plug>(jot-today)`, and a function, as `require("jot").today()`, to bind under a prefix of your own.

`:Jot todos` gathers the to-dos of every note into one buffer, with the app's views: `<CR>` ticks one in its note, `gf` opens its note, and editing the list and writing it changes the to-dos where they are, removes deleted ones and adds new lines to the inbox.

`:help jot` has the rest: every command, the options, and how vimwiki's commands map to Jot's.

## Develop

`make check` formats with [StyLua](https://github.com/JohnnyMorganz/StyLua), lints with [selene](https://github.com/Kampfkarren/selene) and runs the tests in a headless Neovim. Tests that need the server use `$JOT`, else `jot` on the PATH, and are skipped without one.

## License

MIT
