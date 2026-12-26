-- Emulate Lua 5.1/WoW: yielding inside a pcall (within the same coroutine) is an error.
local depth = setmetatable({}, { __mode = "k" })
local MAIN = {}
local rawpcall, rawyield, rawrunning = pcall, coroutine.yield, coroutine.running
local function key() local co, ismain = rawrunning(); if not co or ismain then return MAIN end return co end
pcall = function(f, ...)
  local k = key(); depth[k] = (depth[k] or 0) + 1
  local r = table.pack(rawpcall(f, ...))
  depth[k] = depth[k] - 1
  return table.unpack(r, 1, r.n)
end
coroutine.yield = function(...)
  if (depth[key()] or 0) > 0 then error("attempt to yield across metamethod/C-call boundary") end
  return rawyield(...)
end
