# scroot.nvim

Scrutinize any Neovim buffer using a read-only snapshot and a bottom Markdown
comment drawer, then export feedback for a coding agent. Capture includes
unsaved changes and leaves the original buffer untouched.

## Quick start

1. Run `:Scroot` in a file, scratch buffer, or Fugitive diff view.
2. Select source lines with `V`, press `<CR>`, and write feedback in the drawer.
3. Press `Esc`, then `<C-g>` to return to the source. Gutter dots mark annotated
   lines; `<CR>` on those lines reopens the comment.
4. Use `:w` from either buffer to export the whole review to `/tmp/scroot`.
   The exported file's path is copied to the clipboard.
   Use `:w /path/to/review.md` to choose a destination.

The drawer starts as a full-width bottom split and stays open when you switch
buffers or tabs. Reopening a comment reuses that window, even if you opened
another file there; closing the window causes a new split on the next edit.
Each comment has an unlisted Markdown buffer with its own native undo history.
Closing the drawer retains the comment. Deleting or unloading its buffer removes
the annotation. Use `:Scroot delete` if you want to be able to recover it with
`:Scroot restore`.

Press `q` in the drawer to hide it, or in the source to end the session with an
export/discard/cancel prompt. Closing an exported review with `q` copies its
file path to the clipboard. Discarding feedback leaves the clipboard unchanged.
Closing the source window keeps the review session active. Deleting or
unloading the source review buffer ends the session and clears its comment
buffers. If there is unexported feedback, `:bd` refuses to delete the review.
Use `:w` to export first or `:bd!` to discard the feedback.

## Installation

Requires **Neovim 0.12+**. For a local checkout managed by lazy.nvim, use this
plugin spec.

```lua
{ dir = '/path/to/scroot.nvim', cmd = 'Scroot', opts = {} }
```

No custom parser, compiler, or plugin dependency is required. Source snapshots
use the captured filetype; comments use `markdown`. Your normal filetype,
highlighting, and indentation configuration applies to each buffer separately.

See **`:help scroot`** or [doc/scroot.txt](doc/scroot.txt) for commands,
configuration, adapters, export details, and tests.
