-- RouteScout travel between any two places (not just zone sections): walking, the flight paths
-- you know, and your hearthstone (where it's set, whether it's off cooldown). Used to price
-- trips to other zones and cities (pick-ups, turn-ins) and to order steps that cross zones.
local RS = _G.RouteScout
local Travel = {}
RS.Travel = Travel

local HEARTH_ITEM = 6948
local HEARTH_CAST, LOAD = 10, 20      -- seconds: cast + loading screen
local ROAD = 1.3                      -- walking distance vs straight line

local function W() return _G.RouteScoutWorld end
local function speedOf(L) return (L or 1) < 40 and 6.8 or 10.7 end

local function world(map, x, y)
  return RS.Solve and RS.Solve.World(map, x, y)
end
Travel.World = world

local function straight(a, b)
  if not a or not b or a[1] ~= b[1] then return nil end
  return math.sqrt((a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
end

---------------------------------------------------------------------------
-- Places we know: section entries (with the offline ground table between them), flight masters.
---------------------------------------------------------------------------
local nodes, fpw
local function index()
  if nodes then return end
  nodes, fpw = {}, {}
  local w = W()
  if not w then return end
  for _, c in ipairs(w.chunks) do
    if c.e and c.eu then nodes[#nodes + 1] = { id = c.id, w = { c.e[1], c.e[2], c.e[3] } } end
  end
  for i, f in ipairs(w.travel.fps) do
    fpw[i] = world(f.ui, f.x, f.y)
  end
end
function Travel.Reset() nodes, fpw = nil, nil end

local function nearestNode(p)
  local best, bd
  for _, n in ipairs(nodes) do
    local d = straight(p, n.w)
    if d and (not bd or d < bd) then best, bd = n, d end
  end
  return best, bd
end

-- On foot (boats and zeppelins included through the offline table when it's another continent).
local function walk(a, b, L)
  local sp = speedOf(L)
  local d = straight(a, b)
  if d then return d * ROAD / sp end
  index()
  local na, da = nearestNode(a)
  local nb, db = nearestNode(b)
  local w = W()
  local key = (L or 1) < 40 and "g7" or "g10"
  local row = na and w.travel[key][na.id]
  local ti
  if nb then
    for i, id in ipairs(w.travel.ids) do if id == nb.id then ti = i break end end
  end
  local g = row and ti and row[ti]
  if not g then return math.huge end
  -- the boat or zeppelin on the way, if any (first one), so the guide can say which
  local vrow = w.travel[(L or 1) < 40 and "via7" or "via10"]
  vrow = vrow and vrow[na.id]
  local vi = vrow and vrow[ti]
  local via = vi and vi > 0 and w.travel.transports and w.travel.transports[vi]
  return da * ROAD / sp + g + db * ROAD / sp, via
end

-- Flight: walk to a flight master you know, fly, walk from the landing.
local function fly(a, b, L, fps)
  if not fps or not RS.Planner or not RS.Planner.Flights then return math.huge end
  index()
  local F = RS.Planner.Flights(fps)
  if not F then return math.huge end
  local w = W()
  local sp = speedOf(L)
  -- the 3 known flight masters nearest each end
  local function near(p)
    local list = {}
    for id in pairs(F) do
      local i = RS.Planner.FlightIndex(id)
      local d = i and straight(p, fpw[i])
      if d then list[#list + 1] = { id = id, i = i, d = d } end
    end
    table.sort(list, function(x, y) return x.d < y.d end)
    local out = {}
    for k = 1, math.min(3, #list) do out[k] = list[k] end
    return out
  end
  local A, B = near(a), near(b)
  local best, how = math.huge, nil
  for _, x in ipairs(A) do
    for _, y in ipairs(B) do
      if x.id ~= y.id then
        local f = F[x.id] and F[x.id][y.id]
        if f and f < math.huge then
          local t = x.d * ROAD / sp + w.travel.over + f + y.d * ROAD / sp
          if t < best then best, how = t, { mode = "fly", from = w.travel.fps[x.i], to = w.travel.fps[y.i] } end
        end
      end
    end
  end
  return best, how
end

-- ctx: { L, fps = set of known flight node ids, hearth = { w = inn position, inn = inn,
--        readyAt = seconds from now when it's off cooldown }, t = seconds from now }
function Travel.Time(a, b, ctx)
  if not a or not b then return 0, nil end
  ctx = ctx or {}
  local d = straight(a, b)
  if d and d < 600 then return d * ROAD / speedOf(ctx.L), nil end     -- close by: just walk
  local wv, via = walk(a, b, ctx.L)
  local best, how = wv, via and { mode = "walk", via = via } or nil
  local f, fh = fly(a, b, ctx.L, ctx.fps)
  if f < best then best, how = f, fh end
  local h = ctx.hearth
  if h and h.w and (ctx.t or 0) >= (h.readyAt or 0) then
    local rest = straight(h.w, b) or math.huge
    local tail = (rest < 600) and rest * ROAD / speedOf(ctx.L) or math.min(walk(h.w, b, ctx.L), (fly(h.w, b, ctx.L, ctx.fps)))
    local t = HEARTH_CAST + LOAD + tail
    if t < best then best, how = t, { mode = "hearth", inn = h.inn } end
  end
  return best, how
end

---------------------------------------------------------------------------
-- Your hearthstone: where it's set (learned in game), and when it's ready.
---------------------------------------------------------------------------
local function charKey()
  return (UnitName("player") or "?") .. "-" .. ((GetRealmName and GetRealmName() ~= "" and GetRealmName()) or "Forever")
end
local function bindStore()
  RouteScoutDB.bind = RouteScoutDB.bind or {}
  return RouteScoutDB.bind
end

-- The inn (from the data) nearest a position.
function Travel.NearestInn(p, maxYd)
  local w = W()
  if not w or not w.inns or not p then return nil end
  local best, bd
  for _, inn in ipairs(w.inns) do
    local d = straight(p, world(inn.ui, inn.x, inn.y))
    if d and (not bd or d < bd) then best, bd = inn, d end
  end
  if best and (not maxYd or bd <= maxYd) then return best, bd end
end

local function here()
  local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  local pm = map and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(map, "player")
  if not pm then return nil end
  local x, y = pm:GetXY()
  return world(map, x * 100, y * 100)
end

-- Learn where the hearth is: when you set it (you're at the innkeeper), when you arrive by
-- hearthstone, or when you're standing in the inn's area by the innkeeper.
function Travel.LearnBind(reason)
  local name = GetBindLocation and GetBindLocation()
  if not name or name == "" then return end
  local b = bindStore()
  local cur = b[charKey()]
  if cur and cur.name == name and reason ~= "set" and reason ~= "arrived" then return end
  if reason ~= "set" and reason ~= "arrived" and (GetSubZoneText and GetSubZoneText() ~= name) then return end
  local inn = Travel.NearestInn(here(), reason == "arrived" and 250 or 120)
  if inn then b[charKey()] = { name = name, ui = inn.ui, x = inn.x, y = inn.y, inn = inn.name } end
end

function Travel.Bind()
  local b = bindStore()[charKey()]
  local name = GetBindLocation and GetBindLocation()
  if b and name and b.name ~= name then return nil, name end      -- moved since: unknown until learned
  return b, name
end

-- Seconds until the hearthstone is ready (0 = ready), or nil if there isn't one.
function Travel.HearthReady()
  local f = (C_Container and C_Container.GetItemCooldown) or _G.GetItemCooldown
  if not f then return 0 end
  local ok, start, dur = pcall(f, HEARTH_ITEM)
  if not ok then return 0 end
  if not start or start == 0 or not dur then return 0 end
  return math.max(0, start + dur - GetTime())
end

function Travel.Cooldown()
  local f = (C_Container and C_Container.GetItemCooldown) or _G.GetItemCooldown
  local ok, start, dur = pcall(f or function() end, HEARTH_ITEM)
  if ok and dur and dur > 1.5 then RouteScoutDB.hearthCD = dur end
  return RouteScoutDB.hearthCD or 3600
end

-- The hearth as the planner sees it right now.
function Travel.HearthState()
  local b = Travel.Bind()
  if not b then return nil end
  return { w = world(b.ui, b.x, b.y), inn = b, readyAt = Travel.HearthReady(), cd = Travel.Cooldown() }
end

local f = CreateFrame("Frame")
f:SetScript("OnEvent", function(_, event, unit, _, spell)
  if event == "UNIT_SPELLCAST_SUCCEEDED" then
    if unit == "player" and spell == 8690 then
      C_Timer.After(15, function() pcall(Travel.LearnBind, "arrived") end)
    end
  elseif event == "HEARTHSTONE_BOUND" then
    C_Timer.After(1, function() pcall(Travel.LearnBind, "set") end)
  else
    pcall(Travel.LearnBind, "zone")
  end
end)
for _, e in ipairs({ "UNIT_SPELLCAST_SUCCEEDED", "HEARTHSTONE_BOUND", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD" }) do
  pcall(f.RegisterEvent, f, e)
end
