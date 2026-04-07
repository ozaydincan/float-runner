# float-runner.nvim

A stateful, floating terminal code runner for Neovim. Executes scripts and test suites in a centered floating window with asynchronous job control and exit status highlighting.

## Installation

Using [`lazy.nvim`](https://github.com/folke/lazy.nvim):

```lua
{
  "ozaydincan/float-runner.nvim",
  keys = {
    { "<leader>r", "<cmd>RunCode<CR>", desc = "Run Code in Float" },
    { "<leader>t", "<cmd>RunTest<CR>", desc = "Run Tests in Float" },
  },
  opts = {},
}
```

## Configuration

Commands can be static strings or functions receiving `(file, no_ext)` as arguments.

```lua
require('float-runner').setup({
  commands = {
    python = function(f, _) return string.format('python3 -u "%s"', f) end,
    c      = function(f, r) return string.format('gcc "%s" -o "%s" && "./%s"', f, r, r) end,
    cpp    = function(f, r) return string.format('g++ "%s" -o "%s" && "./%s"', f, r, r) end,
    rust   = "cargo run",
  },
  tests = {
    python = "python3 -m pytest -v",
    c      = "make test",
    cpp    = "make test",
    rust   = "cargo test",
  },
  window = {
    width_ratio   = 0.8,
    height_ratio  = 0.8,
    border        = "rounded",
    on_exit_close = false,
  },
  keymaps = {
    close = "q",
    rerun = "r",
  },
})
```

### C and C++ Testing

The default test command for `c` and `cpp` is `make test`. Override it to match your build system:

```lua
require('float-runner').setup({
  tests = {
    -- CMake / CTest
    cpp = "cd build && ctest --output-on-failure",
    c   = "cd build && ctest --output-on-failure",

    -- Meson
    -- cpp = "meson test -C builddir",

    -- Custom script
    -- cpp = "./run_tests.sh",
  },
})
```

## Commands

| Command | Description |
|---|---|
| `:RunCode` | Run the current file using its filetype command |
| `:RunTest` | Run the test suite for the current filetype |
| `:RunAgain` | Rerun the last executed command |
| `:RunClose` | Kill the job and close the floating window |

## Window Keymaps

Available in both Normal and Terminal mode while the floating window is focused:

| Key | Action |
|---|---|
| `q` | Close the window and kill the job |
| `r` | Rerun the current command |
