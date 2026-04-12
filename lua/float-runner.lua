-- lua/float-runner.lua
---@class FloatRunnerWindowConfig
---@field width_ratio number Ratio of editor width for the floating window (default: 0.8).
---@field height_ratio number Ratio of editor height for the floating window (default: 0.8).
---@field border string|string[] Border style for the window (default: "rounded").
---@field on_exit_close boolean Close window automatically if command succeeds (default: false).

---@class FloatRunnerKeymapsConfig
---@field close string Keymap to hide the window from normal mode (default: "q").
---@field rerun string Keymap to rerun the current command from normal mode (default: "r").

---@alias FloatRunnerCmd string | fun(file: string, no_ext: string): string

---@class FloatRunnerConfig
---@field commands table<string, FloatRunnerCmd> Mapping of filetypes to run commands.
---@field tests table<string, FloatRunnerCmd> Mapping of different test frameworks for unit tests.
---@field window FloatRunnerWindowConfig Window dimensions and behavior.
---@field keymaps FloatRunnerKeymapsConfig Buffer-local keymaps for the floating window.

---@class FloatRunner
---@field config FloatRunnerConfig
local M = {}

local default_config = {
	commands = {
		python = function(f, _)
			return string.format('python3 -u "%s"', f)
		end,
		c = function(f, r)
			return string.format('gcc "%s" -o "%s" && "./%s"', f, r, r)
		end,
		cpp = function(f, r)
			return string.format('g++ "%s" -o "%s" && "./%s"', f, r, r)
		end,
		rust = "cargo run",
		go = function(f, _)
			return string.format('go run "%s"', f)
		end,
		zig = "zig build run",
		lua = function(f, _)
			return string.format('luajit "%s"', f)
		end,
	},
	tests = {
		python = "python3 -m pytest -v",
		c = "make test",
		cpp = "make test",
		rust = "cargo test",
		go = "go test ./...",
		zig = "zig build test",
		lua = function(f, _)
			return string.format('busted "%s"', f)
		end,
	},
	window = {
		width_ratio = 0.8,
		height_ratio = 0.8,
		border = "rounded",
		on_exit_close = false,
	},
	keymaps = {
		close = "q",
		rerun = "r",
	},
}

M.config = vim.deepcopy(default_config)

-- ── State ────────────────────────────────────────────────────────────────────

---@class FloatRunnerState
---@field win integer|nil Window ID
---@field buf integer|nil Buffer ID
---@field job integer|nil Terminal job ID
---@field cmd string|nil Last executed command
---@field title string|nil Name of the file
local state = {
	win = nil,
	buf = nil,
	job = nil,
	cmd = nil,
	title = nil,
}

--- Hides the floating window without killing the job or deleting the buffer.
local function hide()
	if state.win and vim.api.nvim_win_is_valid(state.win) then
		vim.api.nvim_win_close(state.win, true)
	end
	state.win = nil
end

--- Completely destroys the current run (kills job, deletes window and buffer).
local function kill()
	if state.job then
		vim.fn.jobstop(state.job)
		state.job = nil
	end
	hide()
	if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
		vim.api.nvim_buf_delete(state.buf, { force = true })
	end
	state.buf = nil
end

-- ── Window ───────────────────────────────────────────────────────────────────

--- Calculates dimensions and opens the centered floating window for a given buffer.
---@param buf integer Buffer ID to attach to the window.
---@param title string The title to display on the top border.
local function show_win(buf, title)
	local W = M.config.window
	local cols, rows = vim.o.columns, vim.o.lines
	local width = math.floor(cols * W.width_ratio)
	local height = math.floor(rows * W.height_ratio)

	local win = vim.api.nvim_open_win(buf, true, {
		relative = "editor",
		width = width,
		height = height,
		col = math.floor((cols - width) / 2),
		row = math.floor((rows - height) / 2),
		style = "minimal",
		border = W.border,
		title = " " .. (title or "") .. " ",
		title_pos = "center",
	})

	-- Notice: We no longer kill the job here! We just clear the window state.
	vim.api.nvim_create_autocmd("WinClosed", {
		pattern = tostring(win),
		once = true,
		callback = function()
			state.win = nil
		end,
	})

	state.win = win
end

--- Toggles the visibility of the current run.
local function toggle()
	if state.win and vim.api.nvim_win_is_valid(state.win) then
		hide()
	elseif state.buf and vim.api.nvim_buf_is_valid(state.buf) then
		show_win(state.buf, state.title)
	else
		-- If there is no active run, default to running the current file
		M.run()
	end
end

-- ── Core ─────────────────────────────────────────────────────────────────────

local ns = vim.api.nvim_create_namespace("float_runner")

--- Spawns the terminal process inside the floating window.
---@param cmd string The shell command to execute.
---@param title string The title for the window.
local function spawn(cmd, title)
	state.cmd = cmd
	state.title = title

	-- Destroy the old run completely before starting a new one
	kill()

	-- Create a fresh, hidden buffer
	state.buf = vim.api.nvim_create_buf(false, true)

	-- Open the window and attach the buffer
	show_win(state.buf, title)

	local km = { buffer = state.buf, silent = true, noremap = true }
	vim.keymap.set("n", M.config.keymaps.close, toggle, km)
	vim.keymap.set("n", M.config.keymaps.rerun, function()
		spawn(state.cmd, title)
	end, km)

	state.job = vim.fn.jobstart(cmd, {
		term = true,
		on_exit = function(_, code)
			state.job = nil
			-- We only care if the BUFFER is valid now. The window might be hidden!
			if not (state.buf and vim.api.nvim_buf_is_valid(state.buf)) then
				return
			end

			vim.defer_fn(function()
				if not (state.buf and vim.api.nvim_buf_is_valid(state.buf)) then
					return
				end

				local ok = code == 0
				local msg = ok and "  PASSED  " or ("  FAILED (exit " .. code .. ")  ")
				local hl = ok and "DiagnosticOk" or "DiagnosticError"

				vim.bo[state.buf].modifiable = true
				local lc = vim.api.nvim_buf_line_count(state.buf)
				vim.api.nvim_buf_set_lines(state.buf, lc, -1, false, { "", msg })
				pcall(vim.api.nvim_buf_set_extmark, state.buf, ns, lc + 1, 0, {
					end_col = #msg,
					hl_group = hl,
				})
				vim.bo[state.buf].modifiable = false

				if state.win and vim.api.nvim_win_is_valid(state.win) then
					if vim.api.nvim_get_current_win() == state.win then
						vim.cmd("stopinsert")
					end
				end

				if ok and M.config.window.on_exit_close then
					hide()
				end
			end, 50)
		end,
	})

	vim.cmd("startinsert")
end

--- Resolves a command table entry into a concrete shell string.
---@param tbl table<string, FloatRunnerCmd> The command table (run or test).
---@param ft string The buffer filetype.
---@param file string The absolute filename.
---@param no_ext string The filename without its extension.
---@return string|nil
local function resolve_cmd(tbl, ft, file, no_ext)
	local gen = tbl[ft]
	if not gen then
		return nil
	end
	if type(gen) == "function" then
		return gen(file, no_ext)
	end
	return gen
end

-- ── Public API ───────────────────────────────────────────────────────────────

function M.run()
	vim.cmd("silent! write")
	local ft = vim.bo.filetype
	local file = vim.fn.expand("%")
	local no_ext = vim.fn.expand("%:r")

	local cmd = resolve_cmd(M.config.commands, ft, file, no_ext)
	if not cmd then
		vim.notify('float-runner: no run command for filetype "' .. ft .. '"', vim.log.levels.WARN)
		return
	end

	spawn(cmd, "  run › " .. vim.fn.expand("%:t"))
end

function M.test()
	vim.cmd("silent! write")
	local ft = vim.bo.filetype
	local file = vim.fn.expand("%")
	local no_ext = vim.fn.expand("%:r")

	local cmd = resolve_cmd(M.config.tests, ft, file, no_ext)
	if not cmd then
		vim.notify('float-runner: no test command for filetype "' .. ft .. '"', vim.log.levels.WARN)
		return
	end

	spawn(cmd, "  tests › " .. ft)
end

function M.setup(user_opts)
	M.config = vim.tbl_deep_extend("force", vim.deepcopy(default_config), user_opts or {})
	vim.api.nvim_create_user_command("RunCode", M.run, {})
	vim.api.nvim_create_user_command("RunTest", M.test, {})
	vim.api.nvim_create_user_command("RunClose", kill, {})
	vim.api.nvim_create_user_command("RunToggle", toggle, {})
	vim.api.nvim_create_user_command("RunAgain", function()
		if state.cmd then
			spawn(state.cmd, state.title)
		else
			M.run()
		end
	end, {})
end

return M
