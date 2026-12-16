_:
let
  # Every mapping here is the same four values — mode, key, action, description —
  # and nothing else, so the entry shape lives in one place instead of being
  # spelled out eight lines at a time. Normal mode is the common case, hence `n`.
  map = mode: key: action: desc: {
    inherit mode key action;
    options.desc = desc;
  };
  n = map "n";
in
{
  programs.nixvim = {
    # Key mappings
    keymaps = [
      # ── Insert mode ──
      (map "i" "jk" "<Esc>" "Exit insert mode")
      (map "i" "kj" "<Esc>" "Exit insert mode")

      # ── Normal mode ──

      # General
      (n "<leader>W" "<cmd>noautocmd w<cr>" "Save without autocmd")
      (n "<C-s>" "<cmd>w<cr>" "Save file")
      (n "<leader>q" "<cmd>q<cr>" "Quit")
      (n "<leader>Q" "<cmd>q<cr>" "Quit")
      (n "<Esc>" "<cmd>nohlsearch<cr>" "Clear search highlight")
      (n "X" "<cmd>bp|bd #<cr>" "Delete buffer (keep window)")
      (n "U" "<C-r>" "Redo")

      # Copy operations
      (n "<leader>Y" "gg\"+yG" "Copy entire buffer")
      (n "yy" "\"+yy" "Yank line to clipboard")

      # Scrolling with centering
      (n "<C-d>" "<C-d>zz" "Scroll down and center")
      (n "<C-u>" "<C-u>zz" "Scroll up and center")

      # Window navigation
      (n "<C-h>" "<C-w>h" "Go to left window")
      (n "<C-j>" "<C-w>j" "Go to lower window")
      (n "<C-k>" "<C-w>k" "Go to upper window")
      (n "<C-l>" "<C-w>l" "Go to right window")
      (n "<C-x>" "<cmd>close<cr>" "Close window")

      # Resize windows
      (n "<C-Up>" "<cmd>resize +2<cr>" "Increase window height")
      (n "<C-Down>" "<cmd>resize -2<cr>" "Decrease window height")
      (n "<C-Left>" "<cmd>vertical resize -2<cr>" "Decrease window width")
      (n "<C-Right>" "<cmd>vertical resize +2<cr>" "Increase window width")

      # Buffer navigation
      (n "<S-h>" "<cmd>bprevious<cr>" "Previous buffer")
      (n "<S-l>" "<cmd>bnext<cr>" "Next buffer")
      (n "<leader>bd" "<cmd>bdelete<cr>" "Delete buffer")

      # Move lines
      (n "<A-j>" "<cmd>m .+1<cr>==" "Move line down")
      (n "<A-k>" "<cmd>m .-2<cr>==" "Move line up")
      (map "v" "<A-j>" ":m '>+1<cr>gv=gv" "Move selection down")
      (map "v" "<A-k>" ":m '<-2<cr>gv=gv" "Move selection up")

      # Stay in indent mode
      (map "v" "<" "<gv" "Indent left")
      (map "v" ">" ">gv" "Indent right")

      # Neo-tree
      (n "<leader>e" "<cmd>Neotree toggle<cr>" "Toggle file explorer")

      # Code outline
      (n "<leader>o"
        "<cmd>lua require('telescope.builtin').lsp_document_symbols({ symbols = { 'class', 'function', 'method', 'constructor', 'interface', 'struct' } })<cr>"
        "Telescope code outline"
      )
      # Telescope resume
      (n "<leader>." "<cmd>Telescope resume<cr>" "Resume last telescope search")

      # Yazi
      (n "-" "<cmd>Yazi<cr>" "Open Yazi")

      # Splits
      (n "<leader>sv" "<cmd>vsplit<cr>" "Vertical split")
      (n "<leader>sh" "<cmd>split<cr>" "Horizontal split")

      # Terminal
      (n "<C-a>" "<cmd>ToggleTerm direction=float<cr>" "Toggle floating terminal")
      (n "<leader>tf" "<cmd>ToggleTerm direction=float<cr>" "Toggle floating terminal")
      (n "<leader>th" "<cmd>ToggleTerm direction=horizontal<cr>" "Toggle horizontal terminal")
      (n "<leader>tv" "<cmd>ToggleTerm direction=vertical<cr>" "Toggle vertical terminal")

      # Markdown
      (n "<leader>mt" "<cmd>Markview toggle<cr>" "Toggle Markview")

      # Git
      (n "<leader>gg" "<cmd>LazyGit<cr>" "Open LazyGit")
      (n "<leader>gb" "<cmd>Gitsigns blame_line<cr>" "Git blame line")
      (n "<leader>gp" "<cmd>Gitsigns preview_hunk<cr>" "Preview hunk")
      (n "<leader>gr" "<cmd>Gitsigns reset_hunk<cr>" "Reset hunk")
      (n "<leader>gs" "<cmd>Gitsigns stage_hunk<cr>" "Stage hunk")
      (n "<leader>gS" "<cmd>Gitsigns stage_buffer<cr>" "Stage buffer")
      (n "<leader>gR" "<cmd>Gitsigns reset_buffer<cr>" "Reset buffer")
      (n "<leader>gu" "<cmd>Gitsigns undo_stage_hunk<cr>" "Undo stage hunk")
      (n "<leader>gU" "<cmd>Gitsigns reset_buffer_index<cr>" "Reset buffer index")
      (n "<leader>gd" "<cmd>Gitsigns diffthis<cr>" "Diff this")
      (n "<leader>w" "<cmd>Telescope live_grep<cr>" "Live grep")
      (n "<leader>gtb" "<cmd>Gitsigns toggle_current_line_blame<cr>" "Toggle line blame")
      (n "<leader>gtd" "<cmd>Gitsigns toggle_deleted<cr>" "Toggle deleted")
      (n "}" "<cmd>Gitsigns next_hunk<cr>" "Next hunk")
      (n "{" "<cmd>Gitsigns prev_hunk<cr>" "Previous hunk")
      (map "v" "<leader>gs" "<cmd>Gitsigns stage_hunk<cr>" "Stage selection")
      (map "v" "<leader>gr" "<cmd>Gitsigns reset_hunk<cr>" "Reset selection")

      # Diagnostics / Trouble
      (n "<leader>xx" "<cmd>Trouble diagnostics toggle<cr>" "Workspace diagnostics")
      (n "<leader>xX" "<cmd>Trouble diagnostics toggle filter.buf=0<cr>" "Buffer diagnostics")
      (n "<leader>xq" "<cmd>Trouble qflist toggle<cr>" "Quickfix list")
      (n "<leader>xl" "<cmd>Trouble loclist toggle<cr>" "Location list")

      # Flash navigation
      (n "s" "<cmd>lua require('flash').jump()<cr>" "Flash jump")
      (n "S" "<cmd>lua require('flash').treesitter()<cr>" "Flash treesitter")
      (map "v" "s" "<cmd>lua require('flash').jump()<cr>" "Flash jump")
      (map "v" "S" "<cmd>lua require('flash').treesitter()<cr>" "Flash treesitter")

      # Comments
      (n "<leader>/" "<cmd>lua require('Comment.api').toggle.linewise.current()<cr>" "Toggle comment")
      (map "v" "<leader>/" "<esc><cmd>lua require('Comment.api').toggle.linewise(vim.fn.visualmode())<cr>"
        "Toggle comment"
      )

      # Terminal mode: toggle terminal
      (map "t" "<C-a>" "<C-\\><C-n><cmd>ToggleTerm<cr>" "Toggle terminal")
    ];

  };
}
