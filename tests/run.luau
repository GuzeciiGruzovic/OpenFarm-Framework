--[[
	OpenFarm test runner (Lune)

	Usage (from the repository root):
		lune run tests/run                 run every spec
		lune run tests/run Inventory       run specs whose file name contains "Inventory"
		lune run tests/run -- --verbose    also print warnings emitted by the framework

	Steps:
	  1. Compiles every .luau file in src/, examples/ and tests/ (syntax check).
	  2. Builds a virtual DataModel from default.project.json.
	  3. Runs each tests/specs/*.spec.luau file in a fresh module environment.
	Exits with code 1 if anything fails.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local task = require("@lune/task")

local Mocks = require("./lib/Mocks")
local TestKit = require("./lib/TestKit")
local VirtualTree = require("./lib/VirtualTree")

local ROOT = string.gsub(string.gsub(process.cwd, "\\", "/"), "/$", "")
if not fs.isFile(ROOT .. "/default.project.json") then
	print("Run the tests from the repository root: lune run tests/run")
	process.exit(2)
end

local verbose = false
local filter = nil
for _, arg in process.args do
	if arg == "--verbose" then
		verbose = true
	elseif string.sub(arg, 1, 2) ~= "--" then
		filter = arg
	end
end

local passed, failed = 0, 0
local failures = {}

local function record(name: string, ok: boolean, err: string?)
	if ok then
		passed += 1
		print("  PASS  " .. name)
	else
		failed += 1
		print("  FAIL  " .. name)
		print("        " .. string.gsub(tostring(err), "\n", "\n        "))
		table.insert(failures, name)
	end
end

-- 1. Syntax check --------------------------------------------------------------

local function collect(dir: string, out: { string })
	if not fs.isDir(dir) then
		return out
	end
	local entries = fs.readDir(dir)
	table.sort(entries)
	for _, entry in entries do
		local path = dir .. "/" .. entry
		if fs.isDir(path) then
			collect(path, out)
		elseif string.sub(entry, -5) == ".luau" then
			table.insert(out, path)
		end
	end
	return out
end

local sources = {}
for _, folder in { "src", "examples", "tests" } do
	collect(ROOT .. "/" .. folder, sources)
end

if filter == nil then
	print("Syntax")
	local syntaxErrors = 0
	for _, path in sources do
		local ok, err = pcall(luau.compile, fs.readFile(path))
		if not ok then
			syntaxErrors += 1
			record("compile " .. string.sub(path, #ROOT + 2), false, err)
		end
	end
	record(string.format("all %d .luau files compile", #sources), syntaxErrors == 0, "see errors above")
end

-- 2. Specs -----------------------------------------------------------------------

local specDir = ROOT .. "/tests/specs"
local specFiles = fs.readDir(specDir)
table.sort(specFiles)

for _, fileName in specFiles do
	if string.sub(fileName, -10) ~= ".spec.luau" then
		continue
	end
	if filter and not string.find(fileName, filter, 1, true) then
		continue
	end
	print(string.sub(fileName, 1, -11))

	local tree = VirtualTree.fromProject(ROOT, "default.project.json")
	local warnLog = {}
	local function captureWarn(...)
		local parts = {}
		for index = 1, select("#", ...) do
			parts[index] = tostring((select(index, ...)))
		end
		local message = table.concat(parts, " ")
		table.insert(warnLog, message)
		if verbose then
			print("        [warn] " .. message)
		end
	end

	local loader = VirtualTree.newLoader(ROOT, {
		task = task,
		warn = captureWarn,
		Vector3 = roblox.Vector3,
		game = tree,
	})

	local kit = TestKit.new()
	local shared = tree.ReplicatedStorage.OpenFarm
	local env = {
		describe = kit.describe,
		it = kit.it,
		beforeEach = kit.beforeEach,
		afterEach = kit.afterEach,
		expect = kit.expect,
		require = loader.require,
		task = task,
		warn = captureWarn,
		Vector3 = roblox.Vector3,
		Tree = tree,
		Shared = shared,
		Server = tree.ServerScriptService.OpenFarmServer,
		Mocks = Mocks.create(loader.require(shared.Signal)),
		Fixtures = require("./lib/Fixtures"),
		RobloxDom = require("./lib/RobloxDom"),
		VirtualTree = VirtualTree,
		ROOT = ROOT,
		WarnLog = warnLog,
		CaptureWarn = captureWarn,
	}

	local path = specDir .. "/" .. fileName
	local okLoad, loadError = pcall(function()
		local chunk = luau.load(fs.readFile(path), { debugName = "tests/specs/" .. fileName, environment = env })
		chunk()
	end)
	if not okLoad then
		record(fileName .. " (loading)", false, loadError)
	else
		for _, result in kit.run() do
			record(result.Name, result.Ok, result.Error)
		end
	end
end

print("")
print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	print("Failures:")
	for _, name in failures do
		print("  - " .. name)
	end
	process.exit(1)
end
process.exit(0)
