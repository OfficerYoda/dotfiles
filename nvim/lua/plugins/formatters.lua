return {
  {
    "stevearc/conform.nvim",
    opts = {
      formatters_by_ft = {
        json = { "prettier" }, -- Ensure JSON uses prettier
        jsonc = { "prettier" }, -- Also for JSON with comments
        fish = { "fish_indent" },
      },
      formatters = {
        -- ktlint 1.8.0 crashes in `--stdin --format` mode when the source
        -- contains a `%` (it passes the formatted code to printf).
        -- Format a temp file in place instead, and give it a PascalCase name
        -- so ktlint's filename rule doesn't fail the run.
        ktlint = {
          stdin = false,
          args = { "--format", "--log-level=none", "$FILENAME" },
          tmpfile_format = "Conform$RANDOM.kt",
          exit_codes = { 0, 1 },
        },
        prettier = {
          prepend_args = {
            "--prose-wrap",
            "always",
            "--print-width",
            "80",
            "--trailing-comma",
            "none",
          },
        },
      },
    },
  },
}
