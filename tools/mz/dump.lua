-- Load Mapzeroth's Forever data files and dump the travel network as JSON.
local root = arg[1]
local addon = { RULESET = "forever" }
setmetatable(addon, { __index = function(t, k) return nil end })
local files = { "Containers", "Nodes_EasternKingdoms", "Nodes_Kalimdor", "Nodes_ZephrasIsle", "Edges", "Flights",
  "Borders", "Pois", "Blackrock", "PathFactors", "Geometry" }
for _, f in ipairs(files) do
  local chunk, err = loadfile(root .. "/Data/Forever/" .. f .. ".lua")
  if not chunk then io.stderr:write(err .. "\n") else
    local ok, e = pcall(chunk, "Mapzeroth", addon)
    if not ok then io.stderr:write(f .. ": " .. tostring(e) .. "\n") end
  end
end
local function enc(v, depth)
  depth = depth or 0
  local t = type(v)
  if t == "number" then return (v ~= v or v == math.huge or v == -math.huge) and "null" or string.format("%.6g", v) end
  if t == "string" then return '"' .. v:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\n', '\\n') .. '"' end
  if t == "boolean" then return tostring(v) end
  if t ~= "table" or depth > 12 then return "null" end
  local n = #v
  local isArr = n > 0
  if isArr then for k in pairs(v) do if type(k) ~= "number" or k > n then isArr = false break end end end
  local out = {}
  if isArr then for i = 1, n do out[i] = enc(v[i], depth + 1) end return "[" .. table.concat(out, ",") .. "]" end
  for k, x in pairs(v) do if type(x) ~= "function" then out[#out + 1] = enc(tostring(k)) .. ":" .. enc(x, depth + 1) end end
  return "{" .. table.concat(out, ",") .. "}"
end
io.write(enc({ nodes = addon.Nodes, edges = addon.Edges, geometry = addon.GeometryPacked, pathFactors = addon.PathFactors }))
