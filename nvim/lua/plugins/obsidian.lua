return {
  "obsidian-nvim/obsidian.nvim",
  version = "*",
  cmd = "Obsidian",
  event = {
    "BufReadPre " .. vim.fn.expand("~") .. "/Documents/vault/**.md",
    "BufNewFile " .. vim.fn.expand("~") .. "/Documents/vault/**.md",
    "BufReadPre " .. vim.fn.expand("~") .. "/Documents/h2d/**.md",
    "BufNewFile " .. vim.fn.expand("~") .. "/Documents/h2d/**.md",
  },
  opts = {
    workspaces = {
      {
        name = "jedi-archives",
        path = vim.fn.expand("~/Documents/vault"),
      },
      {
        name = "house to datacenter",
        path = vim.fn.expand("~/Documents/h2d"),
      },
    },

    legacy_commands = false,
    frontmatter = {
      sort = { "id", "created", "tags", "aliases", "moc" },
    },
    notes_subdir = "inbox",
    new_notes_location = "notes_subdir",
    ui = { enable = false }, -- make render-markdown render everything
    footer = { enabled = false },
    picker = { name = "snacks.picker" },
    attachments = { folder = "attachments" },

    link = {
      style = "wiki",
      format = "shortest",
      auto_update = true,
    },

    checkbox = {
      create_new = true, -- default
      order = { " ", "x" },
    },

    daily_notes = {
      template = "daily-note.md",
      workdays_only = false,
    },

    templates = {
      folder = "templates",
      date_format = "YYYY-MM-DD",
      time_format = "HH:mm",

      customizations = {
        atomic = { notes_subdir = "notes" },
        moc = { notes_subdir = "notes" },
        person = { notes_subdir = "notes" },
      },
    },

    completion = {
      min_chars = 1,
      match_case = false,
      create_new = false,
    },

    note_id_func = function(title)
      if title ~= nil then
        return title
      else
        local date = os.date("%Y%m%d%H%M")
        return "Untitled " .. date
      end
    end,
  },

  keys = {
    -- 1. Note Creation & Templates
    { "<leader>on", "<cmd>Obsidian new<cr>", desc = "New Note" },
    { "<leader>ot", "<cmd>Obsidian new_from_template<cr>", desc = "New from Template" },
    { "<leader>oi", "<cmd>Obsidian template<cr>", desc = "Insert Template" },

    -- 2. Search & Navigation
    { "<leader>os", "<cmd>Obsidian quick_switch<cr>", desc = "Find Note File" },
    { "<leader>ob", "<cmd>Obsidian backlinks<cr>", desc = "Show Backlinks" },
    { "<leader>ol", "<cmd>Obsidian links<cr>", desc = "List All Links" },
    { "<leader>oc", "<cmd>Obsidian toc<cr>", desc = "Table of Contents" },

    -- 3. The "Zettelkasten" Link Follower
    { "<leader>ov", "<cmd>Obsidian follow_link vsplit<cr>", desc = "Follow Link (vsplit)" },

    -- 4. Visual Mode (Note the 'mode' key)
    { "<leader>ol", ":Obsidian link<cr>", mode = "v", desc = "Link Selection" },
    { "<leader>on", ":Obsidian link_new<cr>", mode = "v", desc = "Link to New Note" },
    { "<leader>oe", ":Obsidian extract_note<cr>", mode = "v", desc = "Extract to New Note" },

    -- 5. Daily Log & Productivity
    { "<leader>od", "<cmd>Obsidian today<cr>", desc = "Daily Note" },
    { "<leader>ox", "<cmd>Obsidian toggle_checkbox<cr>", desc = "Toggle Checkbox" },
    { "<leader>op", "<cmd>Obsidian paste_img<cr>", desc = "Paste Image" },

    -- 6. Maintenance
    { "<leader>or", "<cmd>Obsidian rename<cr>", desc = "Rename Note" },
  },
}
