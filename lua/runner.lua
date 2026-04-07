-- tests/float-runner_spec.lua
local runner = require("float-runner")
local assert = require("luassert")

-- ── Helpers ──────────────────────────────────────────────────────────────────

--- Returns the win config if the current window is floating, else nil.
local function current_float_config()
	local cfg = vim.api.nvim_win_get_config(vim.api.nvim_get_current_win())
	return cfg.relative ~= "" and cfg or nil
end

--- Creates a scratch buffer with the given filetype and makes it current.
---@param ft string
---@return integer buf
local function make_buf(ft)
	local buf = vim.api.nvim_create_buf(false, true)
	vim.api.nvim_set_current_buf(buf)
	vim.bo[buf].filetype = ft
	return buf
end

--- Waits up to `timeout_ms` for `predicate()` to return true, polling every
--- `interval_ms`. Returns true if it succeeded, false if it timed out.
---@param predicate fun(): boolean
---@param timeout_ms? integer  default 2000
---@param interval_ms? integer default 50
---@return boolean
local function wait_for(predicate, timeout_ms, interval_ms)
	timeout_ms = timeout_ms or 2000
	interval_ms = interval_ms or 50
	local elapsed = 0
	while elapsed < timeout_ms do
		if predicate() then
			return true
		end
		vim.wait(interval_ms)
		elapsed = elapsed + interval_ms
	end
	return false
end

-- ── Setup / Config ────────────────────────────────────────────────────────────

describe("float-runner: setup & config", function()
	before_each(function()
		runner.setup()
	end)

	it("has sane defaults after bare setup()", function()
		assert.are.same(0.8, runner.config.window.width_ratio)
		assert.are.same(0.8, runner.config.window.height_ratio)
		assert.are.same("rounded", runner.config.window.border)
		assert.is_false(runner.config.window.on_exit_close)
		assert.are.same("q", runner.config.keymaps.close)
		assert.are.same("r", runner.config.keymaps.rerun)
	end)

	it("deep-merges window overrides without clobbering siblings", function()
		runner.setup({ window = { border = "single", width_ratio = 0.5 } })
		assert.are.same("single", runner.config.window.border)
		assert.are.same(0.5, runner.config.window.width_ratio)
		-- sibling not in the override must be preserved
		assert.are.same(0.8, runner.config.window.height_ratio)
		assert.is_false(runner.config.window.on_exit_close)
	end)

	it("deep-merges command overrides without clobbering siblings", function()
		runner.setup({ commands = { python = "python3 my_runner.py" } })
		assert.are.same("python3 my_runner.py", runner.config.commands.python)
		-- other commands must still be present
		assert.are.same("cargo run", runner.config.commands.rust)
		assert.is_not_nil(runner.config.commands.c)
	end)

	it("accepts a function as a command value", function()
		local fn = function(f, _)
			return "node " .. f
		end
		runner.setup({ commands = { javascript = fn } })
		assert.are.equal(fn, runner.config.commands.javascript)
	end)

	it("registers all four user commands", function()
		runner.setup()
		local cmds = vim.api.nvim_get_commands({})
		assert.is_truthy(cmds["RunCode"])
		assert.is_truthy(cmds["RunTest"])
		assert.is_truthy(cmds["RunClose"])
		assert.is_truthy(cmds["RunAgain"])
	end)

	it("re-setup overwrites a previous override", function()
		runner.setup({ window = { border = "single" } })
		assert.are.same("single", runner.config.window.border)
		runner.setup()
		assert.are.same("rounded", runner.config.window.border)
	end)
end)

-- ── Window creation ───────────────────────────────────────────────────────────

describe("float-runner: window", function()
	before_each(function()
		runner.setup()
	end)

	after_each(function()
		vim.cmd("RunClose")
	end)

	it("opens a centered floating window for a known filetype", function()
		make_buf("python")
		runner.run()

		local cfg = current_float_config()
		assert.is_not_nil(cfg, "expected a floating window to be current")
		assert.are.same("editor", cfg.relative)
		assert.is_truthy(cfg.zindex)
	end)

	it("respects width_ratio and height_ratio", function()
		runner.setup({ window = { width_ratio = 0.6, height_ratio = 0.5 } })
		make_buf("python")
		runner.run()

		local cfg = current_float_config()
		assert.is_not_nil(cfg)
		local expected_w = math.floor(vim.o.columns * 0.6)
		local expected_h = math.floor(vim.o.lines * 0.5)
		assert.are.same(expected_w, cfg.width)
		assert.are.same(expected_h, cfg.height)
	end)

	it("respects the border option", function()
		runner.setup({ window = { border = "double" } })
		make_buf("python")
		runner.run()

		local cfg = current_float_config()
		assert.is_not_nil(cfg)
		-- border is returned as a table of 8 chars for named styles
		local border = cfg.border
		-- either the string "double" or a table whose entries spell it out
		local ok = border == "double"
			or (type(border) == "table" and vim.inspect(border):find("double"))
		assert.is_truthy(ok, "expected double border, got: " .. vim.inspect(border))
	end)

	it("window title contains the filename", function()
		make_buf("python")
		-- give the buffer a name so expand('%:t') is non-empty
		local tmp = vim.fn.tempname() .. ".py"
		vim.api.nvim_buf_set_name(0, tmp)
		runner.run()

		local cfg = current_float_config()
		assert.is_not_nil(cfg)
		local title = type(cfg.title) == "table" and cfg.title[1][1] or cfg.title
		assert.is_truthy(title and title:find(vim.fn.fnamemodify(tmp, ":t")),
			"title should contain filename, got: " .. tostring(title))
	end)
end)

-- ── Notification on unknown filetype ─────────────────────────────────────────

describe("float-runner: unknown filetype", function()
	before_each(function()
		runner.setup()
	end)

	it("emits a WARN notification for run() on an unmapped filetype", function()
		local captured
		local orig = vim.notify
		vim.notify = function(msg, level)
			captured = { msg = msg, level = level }
		end

		make_buf("brainfuck")
		runner.run()

		vim.notify = orig

		assert.is_not_nil(captured, "expected vim.notify to be called")
		assert.are.same(vim.log.levels.WARN, captured.level)
		assert.is_truthy(captured.msg:find("brainfuck"))
	end)

	it("emits a WARN notification for test() on an unmapped filetype", function()
		local captured
		local orig = vim.notify
		vim.notify = function(msg, level)
			captured = { msg = msg, level = level }
		end

		make_buf("brainfuck")
		runner.test()

		vim.notify = orig

		assert.is_not_nil(captured)
		assert.are.same(vim.log.levels.WARN, captured.level)
		assert.is_truthy(captured.msg:find("brainfuck"))
	end)

	it("does NOT open a floating window when filetype is unmapped", function()
		make_buf("brainfuck")
		local orig_notify = vim.notify
		vim.notify = function() end
		runner.run()
		vim.notify = orig_notify

		local cfg = current_float_config()
		assert.is_nil(cfg, "no float should open for an unmapped filetype")
	end)
end)

-- ── RunClose ─────────────────────────────────────────────────────────────────

describe("float-runner: RunClose", function()
	before_each(function()
		runner.setup()
	end)

	it("closes the floating window", function()
		make_buf("python")
		runner.run()
		assert.is_not_nil(current_float_config(), "window should be open")

		vim.cmd("RunClose")
		-- After close the current window should no longer be floating
		local cfg = vim.api.nvim_win_get_config(vim.api.nvim_get_current_win())
		assert.are.same("", cfg.relative)
	end)

	it("is a no-op when no window is open", function()
		-- Should not raise
		assert.has_no.errors(function()
			vim.cmd("RunClose")
		end)
	end)
end)

-- ── RunAgain ─────────────────────────────────────────────────────────────────

describe("float-runner: RunAgain", function()
	before_each(function()
		runner.setup()
	end)

	after_each(function()
		vim.cmd("RunClose")
	end)

	it("falls back to run() when no previous command exists", function()
		-- fresh setup means state.cmd == nil; RunAgain should delegate to run()
		make_buf("python")
		assert.has_no.errors(function()
			vim.cmd("RunAgain")
		end)
		assert.is_not_nil(current_float_config())
	end)

	it("reruns the last command and opens a new float", function()
		make_buf("python")
		runner.run()
		assert.is_not_nil(current_float_config())

		-- Close and rerun
		vim.cmd("RunClose")
		vim.cmd("RunAgain")
		assert.is_not_nil(current_float_config())
	end)
end)

-- ── on_exit behaviour ─────────────────────────────────────────────────────────

describe("float-runner: on_exit status line", function()
	before_each(function()
		runner.setup()
	end)

	after_each(function()
		vim.cmd("RunClose")
	end)

	it("appends a PASSED line after a zero-exit command", function()
		runner.setup({ commands = { sh = "exit 0" } })
		make_buf("sh")
		runner.run()

		local buf = vim.api.nvim_get_current_buf()
		local found = wait_for(function()
			local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
			for _, l in ipairs(lines) do
				if l:find("PASSED") then
					return true
				end
			end
			return false
		end)
		assert.is_true(found, "expected PASSED line in buffer after exit 0")
	end)

	it("appends a FAILED line after a non-zero-exit command", function()
		runner.setup({ commands = { sh = "exit 1" } })
		make_buf("sh")
		runner.run()

		local buf = vim.api.nvim_get_current_buf()
		local found = wait_for(function()
			local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
			for _, l in ipairs(lines) do
				if l:find("FAILED") then
					return true
				end
			end
			return false
		end)
		assert.is_true(found, "expected FAILED line in buffer after exit 1")
	end)

	it("closes automatically when on_exit_close=true and command succeeds", function()
		runner.setup({
			window = { on_exit_close = true },
			commands = { sh = "exit 0" },
		})
		make_buf("sh")
		runner.run()

		local closed = wait_for(function()
			local cfg = vim.api.nvim_win_get_config(vim.api.nvim_get_current_win())
			return cfg.relative == ""
		end)
		assert.is_true(closed, "window should auto-close on success with on_exit_close=true")
	end)

	it("does NOT close when on_exit_close=true but command fails", function()
		runner.setup({
			window = { on_exit_close = true },
			commands = { sh = "exit 1" },
		})
		make_buf("sh")
		runner.run()

		-- Wait for the FAILED line to appear (confirms on_exit ran)
		local buf = vim.api.nvim_get_current_buf()
		wait_for(function()
			local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
			for _, l in ipairs(lines) do
				if l:find("FAILED") then return true end
			end
			return false
		end)

		-- Window should still be open
		local cfg = current_float_config()
		assert.is_not_nil(cfg, "window should remain open after a failed command")
	end)
end)
