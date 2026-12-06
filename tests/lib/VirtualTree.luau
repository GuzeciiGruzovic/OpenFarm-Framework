--[[
	VirtualTree

	Builds an instance-like tree from a Rojo project file using Rojo's file
	rules (init.luau folders become ModuleScripts, *.server.luau becomes a
	Script, *.client.luau a LocalScript, other *.luau files ModuleScripts),
	and loads ModuleScripts with a Roblox-style `script` global and a
	`require` that accepts these virtual instances.

	This lets the framework's Roblox code (require(script.Parent.X)) run
	unmodified under Lune.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local serde = require("@lune/serde")

local VirtualTree = {}

local Methods = {}
local Meta = {}

local function newNode(name: string, className: string, parent, sourcePath: string?)
	local node = setmetatable({}, Meta)
	rawset(node, "Name", name)
	rawset(node, "ClassName", className)
	rawset(node, "__children", {})
	rawset(node, "__order", {})
	rawset(node, "__source", sourcePath)
	if parent then
		rawset(node, "__parent", parent)
		rawget(parent, "__children")[name] = node
		table.insert(rawget(parent, "__order"), node)
	end
	return node
end

Meta.__index = function(self, key)
	if key == "Parent" then
		return rawget(self, "__parent")
	end
	local method = Methods[key]
	if method ~= nil then
		return method
	end
	local child = rawget(self, "__children")[key]
	if child ~= nil then
		return child
	end
	error(string.format("%s is not a valid member of %s", tostring(key), Methods.GetFullName(self)), 2)
end

Meta.__tostring = function(self)
	return rawget(self, "Name")
end

function Methods.FindFirstChild(self, name: string)
	return rawget(self, "__children")[name]
end

function Methods.WaitForChild(self, name: string)
	return rawget(self, "__children")[name]
end

function Methods.GetService(self, name: string)
	return rawget(self, "__children")[name]
end

function Methods.GetChildren(self)
	return table.clone(rawget(self, "__order"))
end

function Methods.IsA(self, className: string): boolean
	return className == "Instance" or rawget(self, "ClassName") == className
end

function Methods.GetFullName(self): string
	local parts = {}
	local node = self
	while node do
		table.insert(parts, 1, rawget(node, "Name"))
		node = rawget(node, "__parent")
	end
	return table.concat(parts, ".")
end

function VirtualTree.isNode(value: any): boolean
	return type(value) == "table" and getmetatable(value) == Meta
end

function VirtualTree.sourcePath(node): string?
	return rawget(node, "__source")
end

local SCRIPT_SUFFIXES = {
	{ ".server.luau", "Script" },
	{ ".client.luau", "LocalScript" },
	{ ".server.lua", "Script" },
	{ ".client.lua", "LocalScript" },
	{ ".luau", "ModuleScript" },
	{ ".lua", "ModuleScript" },
}

local function classify(fileName: string): (string?, string?)
	for _, entry in SCRIPT_SUFFIXES do
		local suffix, className = entry[1], entry[2]
		if #fileName > #suffix and string.sub(fileName, -#suffix) == suffix then
			return string.sub(fileName, 1, -#suffix - 1), className
		end
	end
	return nil, nil
end

local function buildPath(name: string, path: string, parent)
	if fs.isFile(path) then
		local _, className = classify(path)
		assert(className, "unsupported file in project: " .. path)
		return newNode(name, className, parent, path)
	end
	assert(fs.isDir(path), "project path does not exist: " .. path)

	local entries = fs.readDir(path)
	table.sort(entries)

	local initFile, initClass
	for _, entry in entries do
		local base, className = classify(entry)
		if base == "init" then
			initFile, initClass = path .. "/" .. entry, className
		end
	end

	local node = newNode(name, initClass or "Folder", parent, initFile)
	for _, entry in entries do
		local full = path .. "/" .. entry
		if fs.isDir(full) then
			buildPath(entry, full, node)
		else
			local base, className = classify(entry)
			if base and base ~= "init" then
				newNode(base, className :: string, node, full)
			end
		end
	end
	return node
end

local function buildProjectNode(name: string, spec, parent, root: string)
	local node
	if spec["$path"] then
		node = buildPath(name, root .. "/" .. spec["$path"], parent)
	else
		node = newNode(name, spec["$className"] or "Folder", parent, nil)
	end
	local keys = {}
	for key in spec do
		if string.sub(key, 1, 1) ~= "$" then
			table.insert(keys, key)
		end
	end
	table.sort(keys)
	for _, key in keys do
		buildProjectNode(key, spec[key], node, root)
	end
	return node
end

--- Builds the virtual DataModel described by a Rojo project file.
function VirtualTree.fromProject(root: string, projectFile: string)
	local project = serde.decode("json", fs.readFile(root .. "/" .. projectFile))
	return buildProjectNode("game", project.tree, nil, root)
end

--- Creates a module loader. `globals` are copied into every module's
--- environment (task, warn, Vector3, game, ...).
function VirtualTree.newLoader(root: string, globals: { [string]: any })
	local cache = {}
	local loading = {}

	local function requireNode(node)
		if not VirtualTree.isNode(node) then
			error("require expects a virtual instance, got " .. typeof(node), 2)
		end
		local cached = cache[node]
		if cached ~= nil then
			return cached.value
		end
		if rawget(node, "ClassName") ~= "ModuleScript" then
			error("require: " .. node:GetFullName() .. " is not a ModuleScript", 2)
		end
		if loading[node] then
			error("cyclic require of " .. node:GetFullName(), 2)
		end
		loading[node] = true

		local path = rawget(node, "__source")
		local source = fs.readFile(path)
		local env = {}
		for key, value in globals do
			env[key] = value
		end
		env.script = node
		env.require = requireNode

		local debugName = string.sub(path, #root + 2)
		local chunk = luau.load(source, { debugName = debugName, environment = env })
		local value = chunk()
		loading[node] = nil
		cache[node] = { value = value }
		return value
	end

	--- Compiles a Script or LocalScript node and returns its main function.
	--- Reading the file yields (Lune's fs is asynchronous), so compile first
	--- and then task.spawn the result to run a script up to its first yield.
	local function compileNode(node): () -> ()
		assert(VirtualTree.isNode(node), "compile expects a virtual instance")
		local className = rawget(node, "ClassName")
		assert(className == "Script" or className == "LocalScript", "compile expects a Script or LocalScript")
		local path = rawget(node, "__source")
		local env = {}
		for key, value in globals do
			env[key] = value
		end
		env.script = node
		env.require = requireNode
		return luau.load(fs.readFile(path), { debugName = string.sub(path, #root + 2), environment = env })
	end

	--- Executes a Script or LocalScript node (not cached).
	local function runNode(node)
		compileNode(node)()
	end

	return {
		require = requireNode,
		compile = compileNode,
		run = runNode,
	}
end

return VirtualTree
