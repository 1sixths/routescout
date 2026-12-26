local counts = {}
local function hook()
  local info = debug.getinfo(2, "Sl")
  if info then local k = info.short_src:match("[^/]*$") .. ":" .. (info.currentline or 0); counts[k] = (counts[k] or 0) + 1 end
end
PROF_START = function() debug.sethook(hook, "", 1000) end
PROF_STOP = function()
  debug.sethook()
  local t = {} for k, v in pairs(counts) do t[#t + 1] = { k, v } end
  table.sort(t, function(a, b) return a[2] > b[2] end)
  for i = 1, 25 do if t[i] then print(t[i][1], t[i][2]) end end
end
