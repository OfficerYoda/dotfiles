-- Inside Rex (outside tmux): ctrl+h/j/k/l move between Neovim windows and Rex panes.
-- The Rex half lives in focus_back in ~/.config/rex/init.lua.
return {
  {
    "baggiponte/rex-navigator.nvim",
    main = "rex-navigator",
    cond = function()
      return vim.env.REX_BLOCK ~= nil and vim.env.REX_BLOCK ~= "" and (vim.env.TMUX == nil or vim.env.TMUX == "")
    end,
    lazy = false,
    opts = {},
    -- Declared here too so LazyVim's own <C-h/j/k/l> window maps don't override them.
    keys = {
      { "<c-h>", "<Plug>(RexNavigateLeft)", desc = "Navigate left (Neovim/Rex)" },
      { "<c-j>", "<Plug>(RexNavigateDown)", desc = "Navigate down (Neovim/Rex)" },
      { "<c-k>", "<Plug>(RexNavigateUp)", desc = "Navigate up (Neovim/Rex)" },
      { "<c-l>", "<Plug>(RexNavigateRight)", desc = "Navigate right (Neovim/Rex)" },
    },
  },
}
