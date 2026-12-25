-- Name of the repo's trunk branch ("main" or "master"), or nil if neither exists.
-- Prefers origin/HEAD (the remote's declared default); otherwise checks main, then
-- master, as a remote ref first and then a local one. Resolved per call, not at load,
-- so one config works across repos with different trunk names.
local function default_branch()
  local ref = vim.fn.system({ "git", "symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD" }):gsub("%s+", "")
  if vim.v.shell_error == 0 and ref ~= "" then
    return (ref:gsub("^origin/", ""))
  end
  for _, name in ipairs({ "main", "master" }) do
    for _, candidate in ipairs({ "origin/" .. name, name }) do
      vim.fn.system({ "git", "rev-parse", "--verify", "--quiet", candidate .. "^{commit}" })
      if vim.v.shell_error == 0 then
        return name
      end
    end
  end
end

-- Point gitsigns gutters at the merge-base with `branch` (three-dot review semantics)
-- so hunks reflect only this branch's changes. A nil `branch` means the repo's trunk,
-- resolved by default_branch() at keypress. Prefers `origin/<branch>`, falling back
-- to the local `<branch>` ref when there is no remote one. Returns a keymap callback.
local function gitsigns_base_merge_base(branch)
  return function()
    -- Local copy: assigning to `branch` would pin the first repo's trunk into the closure.
    local branch = branch or default_branch()
    if not branch then
      vim.notify("No main/master branch found", vim.log.levels.ERROR)
      return
    end
    local base = vim.fn.system({ "git", "merge-base", "origin/" .. branch, "HEAD" }):gsub("%s+", "")
    if vim.v.shell_error ~= 0 or base == "" then
      base = vim.fn.system({ "git", "merge-base", branch, "HEAD" }):gsub("%s+", "")
    end
    if vim.v.shell_error ~= 0 or base == "" then
      vim.notify("Could not find a merge-base with " .. branch, vim.log.levels.ERROR)
      return
    end
    require("gitsigns").change_base(base, true)
    vim.notify("gitsigns base → " .. branch .. " merge-base (" .. base:sub(1, 8) .. ")")
  end
end

-- First line of each gitsigns hunk in `buf`, waiting up to a second for gitsigns to attach
-- and diff a buffer just opened. Empty when the buffer is not tracked or has no hunks.
local function hunk_lines(buf)
  local cache = require("gitsigns.cache").cache
  vim.wait(1000, function()
    return cache[buf] ~= nil and cache[buf].hunks ~= nil
  end, 20)
  local lines = {}
  for _, h in ipairs(cache[buf] and cache[buf].hunks or {}) do
    lines[#lines + 1] = math.max(h.added.start, 1)
  end
  return lines
end

-- Files with changes against the gutter base (gitsigns' global base, set by gsi/gsI/gsU/gsc and gdi/gdI;
-- nil = the index, i.e. unstaged changes), plus untracked ones, sorted, relative to `root`.
-- Deleted files are left out: there is nothing to open.
local function changed_files(root)
  local base = require("gitsigns.config").config.base
  local diff = { "git", "-C", root, "diff", "--name-only", "--diff-filter=d" }
  if base then
    diff[#diff + 1] = base
  end
  local files = vim.fn.systemlist(diff)
  vim.list_extend(files, vim.fn.systemlist({ "git", "-C", root, "ls-files", "--others", "--exclude-standard" }))
  table.sort(files)
  return vim.fn.uniq(files)
end

-- Step to the next ("next") or previous ("prev") hunk across files against the gutter base:
-- within this file first, then on to the first (or last) hunk of the next (or previous)
-- changed file in path order, wrapping at the end of the list.
local function nav_hunk_across_files(direction)
  return function()
    local forward = direction == "next"
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local here = hunk_lines(vim.api.nvim_get_current_buf())
    for i = forward and 1 or #here, forward and #here or 1, forward and 1 or -1 do
      if (forward and here[i] > row) or (not forward and here[i] < row) then
        return vim.api.nvim_win_set_cursor(0, { here[i], 0 })
      end
    end

    local root = vim.fn.systemlist({ "git", "rev-parse", "--show-toplevel" })[1]
    if vim.v.shell_error ~= 0 or not root then
      return vim.notify("Not in a git repository", vim.log.levels.ERROR)
    end
    local files = changed_files(root)
    if #files == 0 then
      return vim.notify("No changed files against the gutter base", vim.log.levels.WARN)
    end
    local current = vim.fs.relpath(root, vim.api.nvim_buf_get_name(0)) or ""
    -- Index of the first file after (or last before) this one; this file need not be in the list.
    local start = forward and 1 or #files
    for i, file in ipairs(files) do
      if forward and file > current then
        start = i
        break
      elseif not forward and file < current then
        start = i
      end
    end

    -- Try each file once, from `start` on, skipping any whose hunks gitsigns does not show.
    for step = 0, #files - 1 do
      local index = (start - 1 + (forward and step or -step)) % #files + 1
      vim.cmd.edit(vim.fn.fnameescape(root .. "/" .. files[index]))
      local lines = hunk_lines(vim.api.nvim_get_current_buf())
      if #lines > 0 then
        vim.api.nvim_win_set_cursor(0, { forward and lines[1] or lines[#lines], 0 })
        return vim.notify(("file %d/%d: %s"):format(index, #files, files[index]))
      end
    end
    vim.notify("No hunks in the changed files", vim.log.levels.WARN)
  end
end

return {
  -- Global gitsigns maps; the buffer-local half is in the on_attach further down.
  {
    "lewis6991/gitsigns.nvim",
    keys = {
      -- Across files, against whatever base the gutters show; ]h/[h stay within the file.
      { "<leader>gn", nav_hunk_across_files("next"), desc = "Next hunk (across files)" },
      { "<leader>gp", nav_hunk_across_files("prev"), desc = "Prev hunk (across files)" },
      {
        "<leader>gsq",
        function()
          require("gitsigns").setqflist("all", { open = true })
        end,
        desc = "Quickfix all git hunks (repo-wide)",
      },
      -- Merge-base bases for the standard branches; add more here as needed.
      { "<leader>gsi", gitsigns_base_merge_base(nil), desc = "Gitsigns: diff vs main/master merge-base" },
      { "<leader>gsI", gitsigns_base_merge_base("integration"), desc = "Gitsigns: diff vs integration merge-base" },
      -- Same idea one commit back: gutters show only what the most recent commit changed.
      -- Resolved to a SHA rather than passing "HEAD~1" through, so the base stays put if you
      -- commit again while it is set -- otherwise it would silently slide forward under you.
      -- Not <leader>gsp: that is the buffer-local Preview Hunk Inline, which would shadow it.
      {
        "<leader>gsc",
        function()
          local base = vim.fn.system("git rev-parse --verify --short=8 HEAD~1"):gsub("%s+", "")
          if vim.v.shell_error ~= 0 or base == "" then
            vim.notify("No previous commit (HEAD may be the root commit)", vim.log.levels.ERROR)
            return
          end
          require("gitsigns").change_base(base, true)
          vim.notify("gitsigns base → previous commit (" .. base .. ")")
        end,
        desc = "Gitsigns: diff vs previous commit",
      },
      -- Gutters show only what is not pushed yet. Resolved to a SHA for the same reason as gsc:
      -- after a push, a base of "@{upstream}" would slide forward and every hunk would vanish.
      -- Not <leader>gsu: that is the buffer-local Undo Stage Hunk, which would shadow it.
      {
        "<leader>gsU",
        function()
          local base = vim.fn.system("git rev-parse --verify --short=8 @{upstream}"):gsub("%s+", "")
          if vim.v.shell_error ~= 0 or base == "" then
            vim.notify("No upstream branch to diff against", vim.log.levels.ERROR)
            return
          end
          require("gitsigns").change_base(base, true)
          vim.notify("gitsigns base → upstream as pushed (" .. base .. ")")
        end,
        desc = "Gitsigns: diff vs upstream (unpushed changes)",
      },
      {
        "<leader>gsx",
        function()
          require("gitsigns").change_base(nil, true)
          vim.notify("gitsigns base → index")
        end,
        desc = "Gitsigns: reset base to index",
      },
    },
  },
  { 'tpope/vim-fugitive',
    lazy = false,
  },
  -- Free up <leader>gd (Git Diff hunks) and <leader>gs (Git Status) from the
  -- LazyVim Snacks picker defaults so they can act as the diffview / gitsigns
  -- prefixes — git status moves to <leader>fG. <leader>gD (Git Diff origin) stays
  -- disabled to keep the top-level <leader>g namespace to one key per plugin;
  -- everything diffview is under <leader>gd*.
  {
    "folke/snacks.nvim",
    keys = {
      { "<leader>gd", false },
      { "<leader>gD", false },
      { "<leader>gs", false },
      { "<leader>gp", false }, -- GitHub PRs (open); the key is gitsigns' prev hunk across files
      { "<leader>fG", function() Snacks.picker.git_status() end, desc = "Find git-modified files" },
    },
  },
  -- <leader>gd and <leader>gs are the diffview / gitsigns groups; LazyVim's
  -- <leader>gh "hunks" group is gone.
  {
    "folke/which-key.nvim",
    opts = function(_, opts)
      opts.spec = opts.spec or {}
      for _, group in ipairs(opts.spec) do
        for i = #group, 1, -1 do
          if type(group[i]) == "table" and group[i][1] == "<leader>gh" then
            table.remove(group, i)
          end
        end
      end
      table.insert(opts.spec, {
        mode = { "n", "x" },
        { "<leader>gd", group = "diff view" },
        { "<leader>gs", group = "gitsigns" },
      })
    end,
  },
  -- Free up ]c / [c from treesitter class navigation so gitsigns can claim them.
  {
    "nvim-treesitter/nvim-treesitter-textobjects",
    opts = function(_, opts)
      for _, dir in ipairs({ "goto_next_start", "goto_next_end", "goto_previous_start", "goto_previous_end" }) do
        local keys = vim.tbl_get(opts, "move", "keys", dir)
        if keys then
          keys["]c"], keys["[c"] = nil, nil
        end
      end
    end,
  },
  -- Own the whole gitsigns on_attach rather than chaining LazyVim's: its hunk
  -- actions live under <leader>gh, and buffer-local maps can't be cleanly removed
  -- after the fact. Everything below is the LazyVim set rehomed to <leader>gs,
  -- plus this config's own review bindings.
  {
    "lewis6991/gitsigns.nvim",
    opts = function(_, opts)
      opts.on_attach = function(buffer)
        local gs = package.loaded.gitsigns

        local function map(mode, l, r, desc)
          vim.keymap.set(mode, l, r, { buffer = buffer, desc = desc, silent = true })
        end

        -- Navigation: ]h/[h and ]c/[c both walk hunks (]c/[c falls through to
        -- vim's own diff motions in a diff window); ]C/[C walk hunks with an
        -- auto-opened floating preview for reviewing.
        -- stylua: ignore start
        local function nav(dir, vimkey)
          return function()
            if vim.wo.diff then
              vim.cmd.normal({ vimkey, bang = true })
            else
              gs.nav_hunk(dir)
            end
          end
        end
        map("n", "]h", nav("next", "]c"), "Next Hunk")
        map("n", "[h", nav("prev", "[c"), "Prev Hunk")
        map("n", "]c", nav("next", "]c"), "Next Hunk")
        map("n", "[c", nav("prev", "[c"), "Prev Hunk")
        map("n", "]H", function() gs.nav_hunk("last") end, "Last Hunk")
        map("n", "[H", function() gs.nav_hunk("first") end, "First Hunk")
        map("n", "]C", function() gs.nav_hunk("next", { preview = true }) end, "Next Hunk (preview)")
        map("n", "[C", function() gs.nav_hunk("prev", { preview = true }) end, "Prev Hunk (preview)")
        map({ "n", "x" }, "<leader>gss", ":Gitsigns stage_hunk<CR>", "Stage Hunk")
        map({ "n", "x" }, "<leader>gsr", ":Gitsigns reset_hunk<CR>", "Reset Hunk")
        map("n", "<leader>gsS", gs.stage_buffer, "Stage Buffer")
        map("n", "<leader>gsu", gs.undo_stage_hunk, "Undo Stage Hunk")
        map("n", "<leader>gsR", gs.reset_buffer, "Reset Buffer")
        map("n", "<leader>gsp", gs.preview_hunk_inline, "Preview Hunk Inline")
        map("n", "<leader>gsP", gs.preview_hunk, "Preview Hunk (float)")
        map("n", "<leader>gsb", function() gs.blame_line({ full = true }) end, "Blame Line")
        map("n", "<leader>gsB", function() gs.blame() end, "Blame Buffer")
        map("n", "<leader>gsd", gs.diffthis, "Diff This")
        map("n", "<leader>gsD", function() gs.diffthis("~") end, "Diff This ~")
        map({ "o", "x" }, "ih", ":<C-U>Gitsigns select_hunk<CR>", "GitSigns Select Hunk")
        -- stylua: ignore end
      end
    end,
  },
  {
    "sindrets/diffview.nvim",
    dependencies = { "nvim-lua/plenary.nvim" },
    cmd = { "DiffviewOpen", "DiffviewClose", "DiffviewToggleFiles", "DiffviewFocusFiles", "DiffviewFileHistory" },
    keys = {
      {
        "<leader>gdi",
        function()
          local branch = default_branch()
          if not branch then
            return vim.notify("No main/master branch found", vim.log.levels.ERROR)
          end
          -- Prefer the remote ref (a stale local trunk would drag already-merged commits into
          -- the diff); fall back to the local branch when the repo has no origin copy of it.
          local ref = "origin/" .. branch
          vim.fn.system({ "git", "rev-parse", "--verify", "--quiet", ref .. "^{commit}" })
          if vim.v.shell_error ~= 0 then
            ref = branch
          end
          -- Same base for the gutters, so gf then <leader>gn steps the diff shown here. Closing
          -- diffview keeps that base; <leader>gsx resets it.
          gitsigns_base_merge_base(nil)()
          vim.cmd("DiffviewOpen " .. ref .. "...HEAD --imply-local")
        end,
        desc = "Diff vs main|master merge-base (incl. uncommitted)",
      },
      {
        "<leader>gdI",
        function()
          gitsigns_base_merge_base("integration")()
          vim.cmd("DiffviewOpen origin/integration...HEAD --imply-local")
        end,
        desc = "Diff vs origin/integration (incl. uncommitted)",
      },
      {
        "<leader>gdx",
        function()
          require("gitsigns").change_base(nil, true)
          vim.cmd("DiffviewOpen")
        end,
        desc = "Diff working tree (uncommitted)",
      },
      { "<leader>gdD", "<cmd>DiffviewClose<cr>",                                 desc = "Close diffview" },
    },
    config = function()
      require("diffview").setup({
        diff_binaries = false,    -- Show diffs for binaries
        enhanced_diff_hl = true,  -- Better syntax highlighting
        use_icons = true,         -- Requires nvim-web-devicons
        signs = {
          fold_closed = "",
          fold_open = "",
        },
        file_panel = {
          listing_style = "tree",  -- One of 'list' or 'tree'
          tree_options = {
            flatten_dirs = true,
            folder_statuses = "only_folded",
          },
          win_config = {
            position = "left",
            width = 35,
          },
        },
        file_history_panel = {
          log_options = {
            git = {
              single_file = {
                diff_merges = "combined",
              },
              multi_file = {
                diff_merges = "first-parent",
              },
            },
          },
          win_config = {
            position = "bottom",
            height = 16,
          },
        },
      })
    end,
  },
}
