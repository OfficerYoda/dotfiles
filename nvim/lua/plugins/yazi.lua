return {
  "mikavilpas/yazi.nvim",
  version = "*", -- use the latest stable version
  event = "VeryLazy",
  opts = {},
  config = function(_, opts)
    require("yazi").setup(opts)
    -- ponytail: preload runtime modules on VeryLazy so the first <leader>i doesn't pay cold require/Defender cost
    require("yazi.utils")
    require("yazi.window")
    require("yazi.process.yazi_process")
  end,
  dependencies = {
    { "nvim-lua/plenary.nvim", lazy = true },
  },
  keys = {
    -- 👇 in this section, choose your own keymappings!
    {
      "<leader>i",
      mode = { "n", "v" },
      "<cmd>Yazi<cr>",
      desc = "Open yazi at the current file",
    },
    {
      -- Open in the current working directory
      "<leader>I",
      "<cmd>Yazi cwd<cr>",
      desc = "Open the file manager in nvim's working directory",
    },
  },
}
