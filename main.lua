local api = require("api")

-- Pack Placer: draws on the ground the area a trade pack takes when you put
-- it down (the game puts it under your feet), so you see where it will land
-- before you place it. "Stamp" remembers a placed pack and shows the spots
-- right next to it: stand so the outline turns green and put the next pack
-- down. Every pack faces the same way anywhere in the world; the spots form a
-- square grid (rows along the square scarecrow, turned with Turn) or a
-- honeycomb. The game puts a pack down a bit ahead of you: after putting one
-- down, Ahead / Right +/- move its orange outline onto the real pack, and
-- that offset is used from then on.
-- The size, the shift and the turn of the outline are tuned in the panel
-- (right-click the small "Pack" button) until it matches a real pack.
local addon = {
    name = "Pack Placer",
    author = "Ako/Defou1t",
    desc = "Shows on the ground where a trade pack will be put down.",
    version = "0.21.0"
}

local DATA_FILE = "pack_placer_data.lua"
local OWNER_FILE = "pack_placer_owner.lua"
-- Height jumps and the item on the back, to check the ground tracking in game.
local DEBUG_FILE = "pack_placer_debug.lua"

local C = {
    DOT = 6,               -- dot size, px
    STEP = 0.25,           -- metres between outline dots
    POOL = 1000,           -- dots drawn at most
    FIELD_RANGE = 5,       -- metres: scarecrow borders farther than this are not drawn
    FIELD_SNAP = 8,        -- metres: "set here" puts a field on this world grid
    MAX_FIELDS = 20,
    SPOTS_RANGE = 7,       -- metres: free spots are drawn around packs this close
    RANGE = 7,             -- metres: pack outlines farther than this are not drawn
    WALK_MIN = 0.15,       -- metres walked before the walking direction counts
    MATCH = 0.2,           -- metres: closer than this to a free spot = green
    OVERLAP = 0.02,        -- metres the outline may cut into a stamped pack and stay green
    MAX_STAMPS = 40,
    SAVE_DELAY_MS = 1500,
    -- The game's height of a character sways with the idle animation (about
    -- +-0.4 m) and is 1.2-1.5 m higher with a pack on the back: the outline
    -- uses the average of the last SMOOTH_MS and its own offset with a pack.
    SMOOTH_MS = 1200,
    SAMPLE_MS = 50,
    BACK_MS = 200,         -- the item on the back is read this often
    TURNED = 25,           -- degrees the camera turned since your last step: facing may be stale
    SETTLE_MS = 1200,      -- after putting a pack down, your height without it is read
    BACKWARDS = 150,       -- degrees between your step and the camera: walking backwards
    PICKUP = 1.4,          -- metres: picking a pack up removes the nearest stamp this close
                           -- (in game you pick up about 1 m from the pack centre)
}

local HEADINGS = {"turn", "walk", "camera", "fixed"}
local HEADING_TITLES = {turn = "walk + turns", walk = "walk", camera = "camera", fixed = "fixed"}

local state = {
    on = true,
    schema = 6,
    shape = "circle",      -- circle / square
    grid = "square",       -- square / hex: where the spots next to a pack are
    heading = "camera",    -- the pack goes down ahead of where you face (your
                           -- character faces the camera's way, even walking sideways)
    width = 1.5,           -- metres: circle diameter, square left-right
    length = 1.5,          -- metres, front-back
    forward = 0,           -- metres, outline centre ahead of you
    side = 0,              -- metres, to the right
    turn = 0,              -- degrees added to the direction
    gap = 0,               -- metres between stamped packs and their neighbours
    -- The game's position of a character is about a metre above the feet:
    -- the outline is drawn this much lower. Right when the circle stays
    -- under the feet while the camera turns around.
    height = -2.2,
    packHeight = -3.3,     -- the same with a pack on the back (reads ~1.1 m higher)
    onlyCarrying = true,   -- your own outline only with a pack on the back (or settings open)
    calibrated = false,    -- Ahead / Right were fitted to a pack put down
    autoStamp = true,      -- stamp every pack you put down, at your feet
    stamps = {},           -- {x, y, z, a} packs already put down
    fields = {},           -- {x, y, size}: scarecrow fields, x / y = south-west corner
    lifts = {},            -- [pack name] = metres you read higher carrying it
    x = 40, y = 300,       -- the small button
    compact = false,       -- the bar shows only the pack and On / Off
    icon = "",             -- picture of the last pack carried (the bar's pack button)
    dropAction = "",       -- the game's key action the pack button presses (an action
                           -- bar slot holding the skill "Drop Trade Pack")
}

local ui = {dots = {}}
local alive = true
local idSuffix, instanceId = "", ""
local dirty, saveAtMs = false, nil
local lastOwnerCheckMs = -100000
local angle = math.pi / 2  -- world direction of "forward", radians
local walkX, walkY = nil, nil
local walkAngle = nil      -- direction of your last step
local used, shown = 0, 0
local samples = {}         -- recent {z, ms} of the player, since the back item changed
local lastSampleMs = -100000
local debugLines, debugDirty, debugWriteMs = {}, false, -100000
local probeLines = {}  -- load-time API checks, kept apart so events do not push them out
local back, backReadMs = nil, -100000
local backIsPack = false
local seenItems = {}
local barActions, actionTitle  -- defined with the bar, used by the panel
-- Loading a pack into a vehicle or onto a stand, or selling it, takes it off
-- your back like putting it down: the game's interaction events around that
-- moment tell them apart (a guess until the journal confirms it).
local lastInteractMs = -100000
local OTHER_PLACE_MS = 2500
-- What the game cast last: putting a pack on the ground is the spell "Drop
-- Specialty", picking it up "Collect"; a vehicle or storage is "Store Trade
-- Pack" / "Retrieve Trade Pack" (seen in game). The cast decides it when
-- there was one; the interaction events above are the fallback.
local lastCast = nil              -- {name, ms}
local CAST_MS = 4000
local GROUND_CASTS = {["Drop Specialty"] = true}
local PICKUP_CASTS = {["Collect"] = true}

local function recentCast(ms)
    if lastCast and ms - lastCast.ms <= CAST_MS then return lastCast.name end
end

local function log(message)
    pcall(function() api.Log:Info("[Pack Placer] " .. tostring(message)) end)
end

local function nowMs()
    local ok, value = pcall(function() return api.Time:GetUiMsec() end)
    return ok and tonumber(value) or 0
end

-- ============================================================ storage

local function ownedByOther()
    local ok, onDisk = pcall(api.File.Read, api.File, OWNER_FILE)
    return ok and type(onDisk) == "table" and onDisk.owner ~= nil and tostring(onDisk.owner) ~= instanceId
end

local function hideDots()
    for i = 1, shown do pcall(function() ui.dots[i]:Show(false) end) end
    shown = 0
end

local function retire()
    if not alive then return end
    alive = false
    hideDots()
    pcall(function() ui.bar:Show(false) end)
    pcall(function() ui.panel:Show(false) end)
    pcall(function() ui.fieldWin:Show(false) end)
    log("An older copy switched itself off: a newer one is running.")
end

local function writeNow()
    dirty, saveAtMs = false, nil
    if ownedByOther() then return retire() end
    local ok, err = pcall(api.File.Write, api.File, DATA_FILE, state)
    if not ok then log("Save failed: " .. tostring(err)) end
end

local function saveLater()
    dirty = true
    saveAtMs = saveAtMs or (nowMs() + C.SAVE_DELAY_MS)
end

local function load()
    local ok, loaded = pcall(api.File.Read, api.File, DATA_FILE)
    if not ok or type(loaded) ~= "table" then return end
    for key, value in pairs(state) do
        if key ~= "stamps" and key ~= "packs" and key ~= "fields" and type(loaded[key]) == type(value) then state[key] = loaded[key] end
    end
    -- 0.1.0 started with a turning square; packs are fixed circles.
    if (tonumber(loaded.schema) or 1) < 2 then
        state.shape, state.heading = "circle", "fixed"
    end
    -- Before 0.5.0 Height was added to the lowest height seen lately, with or
    -- without a pack: it means something else now, start from the defaults.
    -- Stamps kept the height without it.
    local old = (tonumber(loaded.schema) or 1) < 3
    if old then
        state.height, state.packHeight = -2.2, -3.3
        state.heading, state.grid = "walk", "square"
        saveLater()
    end
    -- 0.5.0 defaults (-1.0 / -2.2) were too high: the first game test put
    -- "With pack" at -3.3, so without a pack it is about -2.2.
    if (tonumber(loaded.schema) or 1) < 4 then
        if loaded.height == -1 then state.height = -2.2 end
        if loaded.packHeight == -2.2 then state.packHeight = -3.3 end
        saveLater()
    end
    -- 0.11.0: "walk + turns" follows turning on the spot too.
    if (tonumber(loaded.schema) or 1) < 5 and state.heading == "walk" then
        state.heading = "turn"
        saveLater()
    end
    -- 0.14.0: in game the character always faces the camera's way (it
    -- walks sideways and backwards without turning), so camera is right.
    if (tonumber(loaded.schema) or 1) < 6 and (state.heading == "turn" or state.heading == "walk") then
        state.heading = "camera"
        saveLater()
    end
    state.schema = 6
    if type(loaded.lifts) == "table" then
        for name, v in pairs(loaded.lifts) do
            if type(name) == "string" and tonumber(v) then state.lifts[name] = tonumber(v) end
        end
    end
    if type(loaded.stamps) == "table" then
        for _, s in ipairs(loaded.stamps) do
            if type(s) == "table" and tonumber(s.x) and tonumber(s.y) and tonumber(s.z) and tonumber(s.a) then
                local z = tonumber(s.z)
                if (tonumber(loaded.schema) or 1) < 3 then z = z + (tonumber(loaded.height) or -1) end
                state.stamps[#state.stamps + 1] = {x = tonumber(s.x), y = tonumber(s.y), z = z, a = tonumber(s.a)}
            end
        end
    end
    if type(loaded.fields) == "table" then
        for _, f in ipairs(loaded.fields) do
            if type(f) == "table" and tonumber(f.x) and tonumber(f.y) and (f.size == 8 or f.size == 16) then
                state.fields[#state.fields + 1] = {x = tonumber(f.x), y = tonumber(f.y), size = f.size}
            end
        end
    end
    local known = false
    for _, h in ipairs(HEADINGS) do known = known or h == state.heading end
    if not known then state.heading = "fixed" end
    if state.shape ~= "square" then state.shape = "circle" end
    if state.grid ~= "hex" then state.grid = "square" end
end

local function guarded(fn, loop)
    return function(...)
        if not alive then return end
        local ms = nowMs()
        if not loop or ms - lastOwnerCheckMs >= 2000 then
            lastOwnerCheckMs = ms
            if ownedByOther() then return retire() end
        end
        local ok, err = pcall(fn, ...)
        if not ok then log("Error: " .. tostring(err)) end
    end
end

-- ============================================================ world

local function playerPos()
    local ok, a, b, c = pcall(function() return api.Unit:UnitWorldPosition("player") end)
    if not ok then return nil end
    if type(a) == "table" then
        a, b, c = a.x or a[1], a.y or a[2], a.z or a[3]
    end
    a, b, c = tonumber(a), tonumber(b), tonumber(c)
    if not (a and b and c) then return nil end
    return a, b, c
end

-- Screen pixels of a world point, or nil when it is behind the camera.
local function project(x, y, z)
    local ok, sx, sy, d = pcall(function() return X2Util:ConvertWorldToScreen(x, y, z) end)
    if not ok then return nil end
    sx, sy, d = tonumber(sx), tonumber(sy), tonumber(d)
    if not (sx and sy and d) or d <= 0.2 then return nil end
    return sx, sy
end

-- The ground direction that goes "up" on the screen: where the camera looks.
local function cameraAngle(px, py, pz)
    -- Central differences 5 cm around you: the screen's vertical line through
    -- you is a straight line on the ground, so its direction comes out exact.
    local e = 0.05
    local xa, ya = project(px - e, py, pz)
    local xb, yb = project(px + e, py, pz)
    local xc, yc = project(px, py - e, pz)
    local xd, yd = project(px, py + e, pz)
    if not (xa and xb and xc and xd) then return nil end
    local a, b, c, d = xb - xa, xd - xc, yb - ya, yd - yc
    local det = a * d - b * c
    if math.abs(det) < 1e-6 then return nil end
    -- J * f = (0, -1)  =>  f = (b, -a) / det
    local fx, fy = b / det, -a / det
    if fx == 0 and fy == 0 then return nil end
    return math.atan2(fy, fx)
end

local function note(text)
    debugLines[#debugLines + 1] = string.format("%.1f", nowMs() / 1000) .. " " .. tostring(text)
    while #debugLines > 150 do table.remove(debugLines, 1) end
    debugDirty = true
end
local function probe(text)
    if #probeLines < 80 then probeLines[#probeLines + 1] = tostring(text) end
    note(text)
end

-- The item on your back: name, whether it is something you put down (a trade
-- pack: cheese and honey are "Specialty", other packs and fish have other
-- categories - anything but a glider counts) and its picture.
local GLIDERS = {Glider = true, Magithopter = true}
local function backItem()
    local slot = EQUIP_SLOT and EQUIP_SLOT.BACKPACK
    if not slot then return "", false end
    local ok, info = pcall(function() return api.Equipment:GetEquippedItemTooltipInfo(slot) end)
    if not ok or type(info) ~= "table" or type(info.name) ~= "string" then return "", false end
    local category = type(info.category) == "string" and info.category or ""
    return info.name, category ~= "" and not GLIDERS[category], type(info.path) == "string" and info.path or nil
end

-- Average height; with untilMs only samples taken before then.
local function avgZ(untilMs)
    local sum, n = 0, 0
    for _, e in ipairs(samples) do
        if not untilMs or e.ms <= untilMs then sum, n = sum + e.z, n + 1 end
    end
    if n == 0 then return nil end
    return sum / n
end

local function carrying()
    return backIsPack
end

-- Ground under you: the smoothed height minus the offset for what is on
-- your back.
-- With a pack: the lift learned for that pack (cheese ~0.75 m, honey ~1.1 m),
-- else With pack.
local function packOffset()
    local lift = back and state.lifts[back]
    return lift and state.height - lift or state.packHeight
end

local function groundZ(pz)
    return (avgZ() or pz) + (carrying() and packOffset() or state.height)
end

local function addStamp(x, y, z, a)
    ui.redo = {}
    table.insert(state.stamps, {x = x, y = y, z = z, a = a})
    while #state.stamps > C.MAX_STAMPS do table.remove(state.stamps, 1) end
    saveLater()
end

-- Undo takes the newest stamp away, Oldest the oldest one, Clear all of
-- them; Redo puts back what the last of those took (until a new pack is
-- stamped).
local function pushRedo(list, first)
    if #list == 0 then return end
    ui.redo = ui.redo or {}
    ui.redo[#ui.redo + 1] = {stamps = list, first = first}
end

local function undoStamp()
    local s = table.remove(state.stamps)
    if s then pushRedo({s}) end
    saveLater()
end

local function dropOldest()
    local s = table.remove(state.stamps, 1)
    if s then pushRedo({s}, true) end
    saveLater()
end

local function redoStamp()
    local entry = ui.redo and table.remove(ui.redo)
    if not entry then return end
    for i, s in ipairs(entry.stamps) do
        if entry.first then table.insert(state.stamps, i, s) else table.insert(state.stamps, s) end
    end
    saveLater()
end

local function clearStamps()
    pushRedo(state.stamps)
    state.stamps = {}
    saveLater()
end

-- A pack was put down: it stands where your feet were.
local function gridAngle()
    return math.pi / 2 + math.rad(state.turn)
end

-- Where a pack goes when you put it down at x, y facing a: Ahead / Right.
local function packSpot(x, y, a)
    local fx, fy = math.cos(a), math.sin(a)
    return x + fx * state.forward + fy * state.side, y + fy * state.forward - fx * state.side
end

-- Your target when a pack leaves your back: loading a pack into a vehicle
-- or onto a stand also takes it off your back, so this is looked at to
-- tell those from putting it on the ground (fields once per name).
local seenTargets = {}
local function targetText()
    local okName, name = pcall(function() return api.Unit:UnitName("target") end)
    if not okName or type(name) ~= "string" or name == "" then return "no target" end
    local okDist, dist = pcall(function() return api.Unit:UnitDistance("target") end)
    if not seenTargets[name] then
        seenTargets[name] = true
        local ok, info = pcall(function() return api.Unit:UnitInfo("target") end)
        if ok and type(info) == "table" then
            local parts = {}
            for k, v in pairs(info) do
                local t = type(v)
                if t == "number" or t == "boolean" or (t == "string" and #v <= 40) then
                    parts[#parts + 1] = tostring(k) .. "=" .. tostring(v)
                end
            end
            table.sort(parts)
            note("target '" .. name .. "': " .. table.concat(parts, " "))
        end
    end
    return string.format("target '%s' %s m", name, okDist and tostring(dist) or "?")
end

-- Compass text of a world direction: x is east, y is north (the map's
-- longitude / latitude), 0 = north, clockwise.
local SIDES = {"N", "NE", "E", "SE", "S", "SW", "W", "NW"}
local function compass(a)
    local deg = math.floor((90 - math.deg(a)) % 360 + 0.5) % 360
    return SIDES[math.floor((deg + 22.5) / 45) % 8 + 1] .. " " .. deg .. " deg"
end

local function placed(p)
    note(string.format("placed '%s' at x %.2f y %.2f facing %s%s; %s", p.from, p.x, p.y, compass(p.a),
        ui.turned and string.format(" (camera turned %d deg since the last step)", ui.turned) or "", targetText()))
    ui.lastPlace = {x = p.x, y = p.y, a = p.a}
    local cast = p.ms and recentCast(p.ms)
    local elsewhere
    if cast then
        elsewhere = not GROUND_CASTS[cast]
        if elsewhere then note("'" .. cast .. "': not put on the ground - not stamped") end
    else
        elsewhere = p.ms and p.ms - lastInteractMs < OTHER_PLACE_MS
        if elsewhere then note("an interaction just before: loaded or sold, not put on the ground - not stamped") end
    end
    p.ground_ok = not elsewhere
    if state.autoStamp and not elsewhere then
        local cx, cy = packSpot(p.x, p.y, p.a)
        -- put down on a green spot: the pack stands on that spot (the game
        -- would not let it overlap), so the stamp snaps there
        local m = ui.matchSpot
        if m then
            note(string.format("on the green spot: stamp x %.2f y %.2f instead of %.2f %.2f", m.x, m.y, cx, cy))
            cx, cy = m.x, m.y
        end
        addStamp(cx, cy, p.ground, gridAngle())
        ui.lastPlace.stamp = state.stamps[#state.stamps]
        ui.lastAuto = {stamp = ui.lastPlace.stamp, ms = p.ms, sure = cast ~= nil}
    end
    -- the lift is learned only on the ground (a vehicle or a stand reads
    -- differently: 1.29 m instead of 0.75 for cheese)
    if p.ms and p.ground_ok then ui.settle = {ms = p.ms, before = p.before, stamp = ui.lastPlace.stamp, name = p.from} end
    if not state.calibrated then
        ui.calibText = "Fit the orange outline on the pack: Ahead/Right"
    end
    if ui.refreshPanel then ui.refreshPanel() end
end

-- A pack picked up (trade packs cannot go into the bag): its stamp is the
-- nearest one to you.
local function pickedUp(name, x, y)
    local cast = recentCast(nowMs())
    if cast and not PICKUP_CASTS[cast] then
        note(string.format("'%s' took '%s' (not from the ground): stamps kept", cast, name))
        return
    end
    local best, bestD
    for i, s in ipairs(state.stamps) do
        local d = math.sqrt((s.x - x) ^ 2 + (s.y - y) ^ 2)
        if d <= C.PICKUP and (not bestD or d < bestD) then best, bestD = i, d end
    end
    if not best then
        note(string.format("picked up '%s' at x %.2f y %.2f, no stamp near", name, x, y))
        return
    end
    local s = table.remove(state.stamps, best)
    note(string.format("picked up '%s' at x %.2f y %.2f: stamp x %.2f y %.2f removed (%.2f m)", name, x, y, s.x, s.y, bestD))
    if ui.lastPlace and ui.lastPlace.stamp == s then ui.lastPlace = nil end
    saveLater()
    if ui.refreshPanel then ui.refreshPanel() end
end

-- Ahead / Right changed: the pack put down last moves along, so they can be
-- tuned by eye until its outline sits on the real pack.
local function refit()
    local lp = ui.lastPlace
    if not lp or not lp.stamp then return end
    lp.stamp.x, lp.stamp.y = packSpot(lp.x, lp.y, lp.a)
    state.calibrated = true
    ui.calibText = string.format("The pack lands %.2f m ahead, %.2f m right of you.", state.forward, state.side)
    note(ui.calibText)
end

-- Fields of a back item, once per name, to tell packs from gliders later.
local function describe(name)
    if seenItems[name] then return end
    seenItems[name] = true
    local slot = EQUIP_SLOT and EQUIP_SLOT.BACKPACK
    local ok, info = pcall(function() return api.Equipment:GetEquippedItemTooltipInfo(slot) end)
    if not ok or type(info) ~= "table" then return end
    local parts = {}
    for k, v in pairs(info) do
        local t = type(v)
        if t == "number" or t == "boolean" or (t == "string" and #v <= 40) then
            parts[#parts + 1] = tostring(k) .. "=" .. tostring(v)
        end
    end
    table.sort(parts)
    note("item '" .. name .. "': " .. table.concat(parts, " "))
end

-- What the client tells about you, once: looking for a facing direction.
local function describePlayer()
    local function dump(label, fn)
        local ok, info = pcall(fn)
        if not ok or type(info) ~= "table" then
            note(label .. ": " .. tostring(info))
            return
        end
        local parts = {}
        for k, v in pairs(info) do
            local t = type(v)
            if t == "number" or t == "boolean" or (t == "string" and #v <= 40) then
                parts[#parts + 1] = tostring(k) .. "=" .. tostring(v)
            elseif t == "table" then
                parts[#parts + 1] = tostring(k) .. "={...}"
            end
        end
        table.sort(parts)
        note(label .. ": " .. table.concat(parts, " "))
    end
    dump("UnitInfo", function() return api.Unit:UnitInfo("player") end)
    dump("api.Unit", function()
        local names = {}
        for k in pairs(api.Unit) do names[tostring(k)] = true end
        return names
    end)
end

-- Height samples and the back item. A pack leaving your back was put down
-- (in game the bag never takes trade packs); one coming on was picked up.
local function track(ms)
    local px, py, pz = playerPos()
    if not px then return end
    if ms - backReadMs >= C.BACK_MS then
        backReadMs = ms
        local now, isPack, icon = backItem()
        if isPack and icon and icon ~= state.icon then
            state.icon = icon
            saveLater()
            if ui.setPackIcon then ui.setPackIcon() end
        end
        if back == nil then
            back, backIsPack = now, isPack
        elseif now ~= back then
            -- The back item is read every BACK_MS: the height may have
            -- changed already, so only older samples count.
            local before = avgZ(ms - C.BACK_MS - 50) or avgZ() or pz
            note(string.format("back '%s' -> '%s'%s at x %.2f y %.2f, height %.2f", back, now,
                isPack and " (put-down item)" or "", px, py, before))
            if now ~= "" then describe(now) end
            if backIsPack then
                placed({from = back, x = px, y = py, a = angle, before = before, ms = ms,
                    ground = before + packOffset()})
            end
            if isPack then
                ui.settle = nil
                pickedUp(now, px, py)
                if state.lifts[now] then
                    state.packHeight = math.floor((state.height - state.lifts[now]) * 100 + 0.5) / 100
                    if ui.refreshPanel then ui.refreshPanel() end
                end
            end
            back, backIsPack = now, isPack
            samples = {}
            if ui.setPackIcon then ui.setPackIcon() end
        end
    end
    if ms - lastSampleMs >= C.SAMPLE_MS then
        lastSampleMs = ms
        samples[#samples + 1] = {z = pz, ms = ms}
        while #samples > 0 and ms - samples[1].ms > C.SMOOTH_MS do table.remove(samples, 1) end
    end
    -- The pack's stamp goes on the ground measured without the pack (with
    -- Height), and "With pack" learns how much higher you read with one.
    local st = ui.settle
    if st and ms - st.ms >= C.SETTLE_MS then
        ui.settle = nil
        local after = avgZ()
        local lift = after and st.before - after
        if lift and lift > 0.2 and lift < 2.5 then
            if st.stamp then st.stamp.z = after + state.height end
            -- each kind of pack its own lift, averaged (one reading is
            -- off by up to 0.3 m with the idle sway)
            local old = st.name and state.lifts[st.name]
            local mean = math.floor((old and (old + lift) / 2 or lift) * 100 + 0.5) / 100
            if st.name then state.lifts[st.name] = mean end
            local packHeight = math.floor((state.height - mean) * 100 + 0.5) / 100
            note(string.format("height without '%s' %.2f, %.2f m lower (kept %.2f): With pack %.2f -> %.2f",
                tostring(st.name), after, lift, mean, state.packHeight, packHeight))
            state.packHeight = packHeight
            saveLater()
            if ui.refreshPanel then ui.refreshPanel() end
        end
    end
end

-- walk: the direction of your last step. turn: that, plus how far the
-- camera turned since (turning with A / D or the right mouse button turns
-- the camera with you), so the outline follows you all round.
local function updateAngle(px, py, pz)
    if state.heading == "fixed" then
        angle = math.pi / 2
    elseif state.heading == "camera" then
        angle = cameraAngle(px, py, pz) or angle
    else
        if not walkX then walkX, walkY = px, py end
        local dx, dy = px - walkX, py - walkY
        local cam = cameraAngle(px, py, pz)
        if dx * dx + dy * dy >= C.WALK_MIN * C.WALK_MIN then
            walkAngle = math.atan2(dy, dx)
            -- Walking backwards (S): the camera looks the other way than
            -- you move, and you face the camera's way.
            if cam then
                local d = math.abs((walkAngle - cam + math.pi) % (2 * math.pi) - math.pi)
                if math.deg(d) > C.BACKWARDS then walkAngle = walkAngle + math.pi end
            end
            walkX, walkY = px, py
            ui.walkCam = cam
        end
        if not walkAngle then return end
        angle = walkAngle
        if state.heading == "turn" and cam and ui.walkCam then
            angle = walkAngle + (cam - ui.walkCam)
        end
    end
end

-- Outline points (world x, y) of a pack centred at cx, cy turned by a.
local function outline(cx, cy, a)
    local fx, fy = math.cos(a), math.sin(a)
    local rx, ry = fy, -fx
    local pts = {}
    if state.shape == "circle" then
        local r = state.width / 2
        local n = math.max(12, math.floor(2 * math.pi * r / C.STEP))
        for i = 0, n - 1 do
            local t = 2 * math.pi * i / n
            pts[#pts + 1] = {cx + r * math.cos(t), cy + r * math.sin(t)}
        end
        return pts
    end
    local hw, hl = state.width / 2, state.length / 2
    local corners = {{-hw, hl}, {hw, hl}, {hw, -hl}, {-hw, -hl}}
    for i = 1, 4 do
        local p, q = corners[i], corners[i % 4 + 1]
        local len = math.abs(q[1] - p[1]) + math.abs(q[2] - p[2])
        local n = math.max(1, math.floor(len / C.STEP + 0.5))
        for k = 0, n - 1 do
            local s = p[1] + (q[1] - p[1]) * k / n
            local f = p[2] + (q[2] - p[2]) * k / n
            pts[#pts + 1] = {cx + rx * s + fx * f, cy + ry * s + fy * f}
        end
    end
    return pts
end

local function dot(sx, sy, r, g, b, a, size)
    size = size or C.DOT
    if used >= C.POOL then return end
    used = used + 1
    local d = ui.dots[used]
    local scale = ui.uiScale or 1
    local left, top = sx / scale - size / 2, sy / scale - size / 2
    if d.lastX ~= left or d.lastY ~= top then
        d:RemoveAllAnchors()
        d:AddAnchor("TOPLEFT", "UIParent", left, top)
        d.lastX, d.lastY = left, top
    end
    if (d.size or C.DOT) ~= size then
        d:SetExtent(size, size)
        d.size = size
    end
    if d.r ~= r or d.g ~= g or d.b ~= b or d.a ~= a then
        pcall(function() d.fill:SetColor(r, g, b, a) end)
        d.r, d.g, d.b, d.a = r, g, b, a
    end
    if not d.shown then d:Show(true) d.shown = true end
end

local function drawPoints(pts, z, r, g, b, a, size)
    for _, p in ipairs(pts) do
        local sx, sy = project(p[1], p[2], z)
        if sx and sx > 0 and sy > 0 and sx < ui.screenW and sy < ui.screenH then dot(sx, sy, r, g, b, a, size) end
    end
end

-- Spots right next to a stamped pack: a circle has 6 around it (honeycomb),
-- a square 4 (ahead, behind, right, left).
local function neighbours(s)
    if state.grid == "hex" then
        local dist = state.width + state.gap
        local out = {}
        for k = 0, 5 do
            local t = s.a + k * math.pi / 3
            out[#out + 1] = {s.x + dist * math.cos(t), s.y + dist * math.sin(t)}
        end
        return out
    end
    local fx, fy = math.cos(s.a), math.sin(s.a)
    local rx, ry = fy, -fx
    local dl = (state.shape == "circle" and state.width or state.length) + state.gap
    local dw = state.width + state.gap
    -- the 4 sides and the 4 corners (diagonal spots help to aim: put down
    -- beside a pack the new one may land a bit nearer or farther)
    local out = {}
    for i = -1, 1 do
        for j = -1, 1 do
            if i ~= 0 or j ~= 0 then
                out[#out + 1] = {s.x + fx * dl * i + rx * dw * j, s.y + fy * dl * i + ry * dw * j}
            end
        end
    end
    return out
end

local function near(x, y, px, py)
    local dx, dy = x - px, y - py
    return dx * dx + dy * dy <= C.RANGE * C.RANGE
end

-- Scarecrow fields. The game shows a field's border only while you hold a
-- sapling, and addons cannot switch that on, so it is drawn here. Measured
-- on a game screenshot (2026-12-25): the game's red marks stand in the middle
-- of the outermost 1 x 1 m cells of an 8 x 8 m field, which lies along the
-- compass on whole metres (corner x 3240, y 4304 - both multiples of 8, so
-- "set here" tries that grid first and the arrows move it by 1 m).
local function fieldDistance(f, px, py)
    local dx = math.max(f.x - px, 0, px - f.x - f.size)
    local dy = math.max(f.y - py, 0, py - f.y - f.size)
    return math.sqrt(dx * dx + dy * dy)
end

-- The field you stand in, or the nearest one whose border is drawn.
local function currentField()
    local px, py = playerPos()
    if not px then return nil end
    local best, bestD
    for i, f in ipairs(state.fields) do
        local d = fieldDistance(f, px, py)
        if d <= C.FIELD_RANGE and (not bestD or d < bestD) then best, bestD = i, d end
    end
    return best
end

local function setField(size)
    local px, py = playerPos()
    if not px then return end
    local snap = C.FIELD_SNAP
    -- the cell of the grid with your place nearest to its middle
    local x = math.floor((px - size / 2) / snap + 0.5) * snap
    local y = math.floor((py - size / 2) / snap + 0.5) * snap
    -- fields never overlap: the new one replaces what it covers
    for i = #state.fields, 1, -1 do
        local f = state.fields[i]
        if f.x < x + size and x < f.x + f.size and f.y < y + size and y < f.y + f.size then
            table.remove(state.fields, i)
        end
    end
    table.insert(state.fields, {x = x, y = y, size = size})
    while #state.fields > C.MAX_FIELDS do table.remove(state.fields, 1) end
    note(string.format("field %dx%d set at x %d y %d, you at %.2f %.2f", size, size, x, y, px, py))
    saveLater()
end

local function moveField(dx, dy)
    local f = state.fields[currentField() or 0]
    if not f then return end
    f.x, f.y = f.x + dx, f.y + dy
    note(string.format("field %dx%d moved to x %d y %d", f.size, f.size, f.x, f.y))
    saveLater()
end

local function removeField()
    local i = currentField()
    if not i then return end
    table.remove(state.fields, i)
    saveLater()
end

local function squarePoints(x, y, len, step)
    local pts = {}
    for k = 0, math.floor(len / step + 0.5) - 1 do
        local t = k * step
        pts[#pts + 1] = {x + t, y}
        pts[#pts + 1] = {x + len, y + t}
        pts[#pts + 1] = {x + len - t, y + len}
        pts[#pts + 1] = {x, y + len - t}
    end
    return pts
end

local function drawFields(px, py, z)
    for _, f in ipairs(state.fields) do
        if fieldDistance(f, px, py) <= C.FIELD_RANGE then
            -- the edge itself, then the marks where the game puts them
            drawPoints(squarePoints(f.x, f.y, f.size, 0.5), z, 1, 0.25, 0.2, 0.8, 4)
            drawPoints(squarePoints(f.x + 0.5, f.y + 0.5, f.size - 1, 1), z, 1, 0.6, 0.6, 0.95, 11)
        end
    end
end

local function isOpen(win)
    return win and win.IsVisible and win:IsVisible() and true or false
end

local function draw()
    used = 0
    if state.on then
        local px, py, pz = playerPos()
        if px then
            ui.uiScale = tonumber(api.Interface:GetUIScale()) or 1
            ui.screenW = tonumber(api.Interface:GetScreenWidth()) or 1920
            ui.screenH = tonumber(api.Interface:GetScreenHeight()) or 1080
            updateAngle(px, py, pz)
            pz = groundZ(pz)
            local fx, fy = math.cos(angle), math.sin(angle)
            local cx, cy = packSpot(px, py, angle)
            local a = gridAngle()
            ui.current = {x = cx, y = cy, z = pz, a = a}

            if not state.onlyCarrying or carrying() or isOpen(ui.panel) or isOpen(ui.fieldWin) then
                drawFields(px, py, pz)
            end

            -- Free spots next to stamped packs (only the ones nobody took).
            -- Each free spot is a blue cross; only the one nearest to your
            -- outline gets its full outline too.
            local match, best, bestD = false, nil, nil
            local matchX, matchY
            for _, s in ipairs(state.stamps) do
                if near(s.x, s.y, px, py) then
                    if ui.lastPlace and s == ui.lastPlace.stamp then
                        drawPoints(outline(s.x, s.y, s.a), s.z, 1, 0.5, 0.1, 0.95)
                    else
                        drawPoints(outline(s.x, s.y, s.a), s.z, 1, 1, 1, 0.95)   -- white: packs put down before
                    end
                    local dx0, dy0 = s.x - px, s.y - py
                    local spots = dx0 * dx0 + dy0 * dy0 <= C.SPOTS_RANGE * C.SPOTS_RANGE
                    for _, n in ipairs(spots and neighbours(s) or {}) do
                        local taken = false
                        for _, o in ipairs(state.stamps) do
                            local dx, dy = o.x - n[1], o.y - n[2]
                            if dx * dx + dy * dy < 0.25 then taken = true break end
                        end
                        if not taken then
                            local dx, dy = cx - n[1], cy - n[2]
                            local d2 = dx * dx + dy * dy
                            if d2 <= C.MATCH * C.MATCH and (not match or d2 < (ui.matchD2 or 1e9)) then
                                match, matchX, matchY, ui.matchD2 = true, n[1], n[2], d2
                            end
                            if not bestD or d2 < bestD then best, bestD = {n[1], n[2], s.z, s.a}, d2 end
                            for k = -2, 2 do
                                local sx, sy = project(n[1] + 0.12 * k, n[2], s.z)
                                if sx then dot(sx, sy, 0.3, 0.85, 1, 0.9) end
                                if k ~= 0 then
                                    sx, sy = project(n[1], n[2] + 0.12 * k, s.z)
                                    if sx then dot(sx, sy, 0.3, 0.85, 1, 0.9) end
                                end
                            end
                        end
                    end
                end
            end
            if best then drawPoints(outline(best[1], best[2], best[4]), best[3], 0.3, 0.85, 1, 0.5) end
            -- Near a spot is not enough: green only if the outline does not
            -- cut into any stamped pack (in game 1.08 m north-south was
            -- refused, 1.15 m fitted).
            if match then
                for _, o in ipairs(state.stamps) do
                    local dx, dy = cx - o.x, cy - o.y
                    local fx, fy = math.cos(o.a), math.sin(o.a)
                    local along, across = math.abs(dx * fx + dy * fy), math.abs(dx * fy - dy * fx)
                    local inside
                    if state.shape == "circle" then
                        inside = dx * dx + dy * dy < (state.width - C.OVERLAP) ^ 2
                    else
                        inside = along < state.length - C.OVERLAP and across < state.width - C.OVERLAP
                    end
                    if inside then match = false break end
                end
            end
            ui.matchSpot = match and {x = matchX, y = matchY} or nil
            ui.matchD2 = nil

            local panelOpen = isOpen(ui.panel)
            if not state.onlyCarrying or carrying() or panelOpen then
                local r, g, b = 1, 0.85, 0.2
                if match then r, g, b = 0.2, 1, 0.3 end
                -- without a pack (settings open, or "always"): 75% see-through
                local alpha = carrying() and 0.95 or 0.25
                drawPoints(outline(cx, cy, a), pz, r, g, b, alpha)
                -- the middle and a short tick pointing "forward"
                for k = 0, 2 do
                    local sx, sy = project(cx + fx * 0.2 * k, cy + fy * 0.2 * k, pz)
                    if sx then dot(sx, sy, r, g, b, alpha) end
                end
            end
        end
    end
    for i = used + 1, shown do
        local d = ui.dots[i]
        if d.shown then d:Show(false) d.shown = false end
    end
    shown = used
end

-- ============================================================ widgets

local function createDots()
    local holder = api.Interface:CreateEmptyWindow("pack_placer_dots" .. idSuffix, "UIParent")
    holder:SetExtent(1, 1)
    holder:AddAnchor("LEFT", "UIParent", 0, 0)
    holder:Show(true)
    pcall(function() holder:Clickable(false) end)
    ui.holder = holder
    for i = 1, C.POOL do
        local d = holder:CreateChildWidget("window", "pack_placer_dot" .. i .. idSuffix, 0, true)
        d:SetExtent(C.DOT, C.DOT)
        d:AddAnchor("TOPLEFT", "UIParent", 0, 0)
        d.fill = d:CreateColorDrawable(1, 0.85, 0.2, 0.95, "background")
        d.fill:AddAnchor("TOPLEFT", d, 0, 0)
        d.fill:AddAnchor("BOTTOMRIGHT", d, 0, 0)
        pcall(function() d:Clickable(false) end)
        d:Show(false)
        d.shown = false
        ui.dots[i] = d
    end
end

local function makeLabel(parent, id, text, x, y, width, height, size, align)
    local label = parent:CreateChildWidget("label", id .. idSuffix, 0, true)
    label:SetExtent(width, height)
    label:RemoveAllAnchors()
    label:AddAnchor("TOPLEFT", parent, x, y)
    label:SetText(text or "")
    pcall(function()
        label.style:SetAlign(align or ALIGN.LEFT)
        label.style:SetFontSize(size or 14)
        label.style:SetColor(0.08, 0.035, 0.01, 1)
    end)
    label:Show(true)
    return label
end

local function makeButton(parent, id, text, x, y, width, height, callback)
    local button = parent:CreateChildWidget("button", id .. idSuffix, 0, true)
    pcall(function() api.Interface:ApplyButtonSkin(button, BUTTON_BASIC.DEFAULT) end)
    button:SetExtent(width, height)
    button:RemoveAllAnchors()
    button:AddAnchor("TOPLEFT", parent, x, y)
    button:SetText(text)
    button:SetHandler("OnClick", guarded(callback))
    button:Show(true)
    return button
end

local ROWS = {
    {key = "width", title = "Width", step = 0.05, min = 0.3, max = 6, unit = " m"},
    {key = "length", title = "Length", step = 0.05, min = 0.3, max = 6, unit = " m"},
    {key = "forward", title = "Ahead", step = 0.1, min = -3, max = 3, unit = " m"},
    {key = "side", title = "Right", step = 0.1, min = -3, max = 3, unit = " m"},
    {key = "turn", title = "Turn", step = 5, min = -180, max = 180, unit = " deg"},
    {key = "gap", title = "Gap", step = 0.05, min = 0, max = 2, unit = " m"},
    {key = "height", title = "Height", step = 0.1, min = -4, max = 2, unit = " m"},
    {key = "packHeight", title = "With pack", step = 0.1, min = -4, max = 2, unit = " m"},
}

local function fmt(row)
    local v = state[row.key]
    if row.step >= 1 then return string.format("%d%s", v, row.unit) end
    return string.format("%.2f%s", v, row.unit)
end

local function refreshPanel()
    pcall(function()
        ui.onBtn:SetText(state.on and "On" or "Off")
        ui.shapeBtn:SetText(state.shape == "square" and "[ ]" or "( )")
        ui.moreBtn:SetText(state.compact and ">" or "<")
    end)
    if ui.layoutBar then ui.layoutBar() end
    if ui.fieldLabel then
        local f = state.fields[currentField() or 0]
        ui.fieldLabel:SetText(f and string.format("This field: %dx%d, corner x %d y %d", f.size, f.size, f.x, f.y)
            or "No field set here.")
    end
    local p = ui.p
    if not p then return end
    p.onBtn:SetText(state.on and "Outline: On" or "Outline: Off")
    p.shapeBtn:SetText(state.shape == "circle" and "Shape: circle" or "Shape: square")
    p.headBtn:SetText("Facing: " .. HEADING_TITLES[state.heading])
    p.gridBtn:SetText(state.grid == "hex" and "Grid: honeycomb" or "Grid: square")
    p.calibLabel:SetText(ui.calibText or (state.calibrated and ""
        or "Put a pack down, fit its orange outline: Ahead/Right"))
    p.onlyBtn:SetText(state.onlyCarrying and "My outline: only with a pack" or "My outline: always")
    for _, row in ipairs(ROWS) do p.values[row.key]:SetText(fmt(row)) end
    p.autoBtn:SetText(state.autoStamp and "Stamp packs I put down: On" or "Stamp packs I put down: Off")
    p.dropBtn:SetText("Pack button: " .. actionTitle(state.dropAction))
    local text = #state.stamps .. " packs stamped"
    local n = #state.stamps
    if n >= 2 then
        local a, b = state.stamps[n - 1], state.stamps[n]
        local dx, dy = b.x - a.x, b.y - a.y
        text = text .. string.format("; last two %.2f m apart", math.sqrt(dx * dx + dy * dy))
    end
    p.stampsLabel:SetText(text)
end

local PANEL_W, PANEL_H = 300, 696

local function createPanel()
    local win = api.Interface:CreateEmptyWindow("pack_placer_panel" .. idSuffix, "UIParent")
    win:SetExtent(PANEL_W, PANEL_H)
    local paper = win:CreateColorDrawable(0.93, 0.86, 0.69, 0.97, "background")
    paper:AddAnchor("TOPLEFT", win, 0, 0)
    paper:AddAnchor("BOTTOMRIGHT", win, 0, 0)
    win:RemoveAllAnchors()
    win:AddAnchor("TOPLEFT", "UIParent", state.x + 80, math.max(0, state.y - 100))
    pcall(function() win:EnableDrag(true) end)
    win:SetHandler("OnDragStart", guarded(function() win:StartMoving() end))
    win:SetHandler("OnDragStop", guarded(function() win:StopMovingOrSizing() end))
    ui.panel = win
    local p = {values = {}}
    ui.p = p
    makeLabel(win, "pp_title", "Pack Placer", 12, 8, PANEL_W - 50, 26, 18, ALIGN and ALIGN.CENTER)
    makeButton(win, "pp_close", "X", PANEL_W - 34, 6, 27, 27, function() win:Show(false) end)
    p.onBtn = makeButton(win, "pp_on", "", 12, 40, 134, 28, function()
        state.on = not state.on
        saveLater()
        refreshPanel()
    end)
    p.shapeBtn = makeButton(win, "pp_shape", "", 154, 40, 134, 28, function()
        state.shape = state.shape == "circle" and "square" or "circle"
        saveLater()
        refreshPanel()
    end)
    p.gridBtn = makeButton(win, "pp_grid", "", 154, 72, 134, 28, function()
        state.grid = state.grid == "hex" and "square" or "hex"
        saveLater()
        refreshPanel()
    end)
    p.headBtn = makeButton(win, "pp_head", "", 12, 72, 134, 28, function()
        local nextKey = HEADINGS[1]
        for i, h in ipairs(HEADINGS) do
            if h == state.heading then nextKey = HEADINGS[i % #HEADINGS + 1] end
        end
        state.heading = nextKey
        walkX, walkY, walkAngle = nil, nil, nil
        saveLater()
        refreshPanel()
    end)
    for i, row in ipairs(ROWS) do
        local y = 108 + (i - 1) * 32
        makeLabel(win, "pp_t_" .. row.key, row.title, 16, y + 5, 70, 20, 14)
        makeButton(win, "pp_m_" .. row.key, "-", 92, y, 34, 28, function()
            state[row.key] = math.max(row.min, math.floor((state[row.key] - row.step) / row.step + 0.5) * row.step)
            if row.key == "forward" or row.key == "side" then refit() end
            if row.key == "packHeight" and carrying() then state.lifts[back] = state.height - state.packHeight end
            saveLater()
            refreshPanel()
        end)
        p.values[row.key] = makeLabel(win, "pp_v_" .. row.key, "", 130, y + 5, 100, 20, 14, ALIGN and ALIGN.CENTER)
        makeButton(win, "pp_p_" .. row.key, "+", 234, y, 34, 28, function()
            state[row.key] = math.min(row.max, math.floor((state[row.key] + row.step) / row.step + 0.5) * row.step)
            if row.key == "forward" or row.key == "side" then refit() end
            if row.key == "packHeight" and carrying() then state.lifts[back] = state.height - state.packHeight end
            saveLater()
            refreshPanel()
        end)
    end
    local y = 108 + #ROWS * 32 + 6
    makeButton(win, "pp_stamp", "Stamp", 12, y, 94, 28, function()
        if not ui.current then return end
        local m = ui.matchSpot
        addStamp(m and m.x or ui.current.x, m and m.y or ui.current.y, ui.current.z, ui.current.a)
        refreshPanel()
    end)
    -- Undo / Clear keep what they took away; Redo puts it back (until a new
    -- pack is stamped).
    makeButton(win, "pp_undo", "Undo", 110, y, 58, 28, function() undoStamp() refreshPanel() end)
    makeButton(win, "pp_redo", "Redo", 170, y, 58, 28, function() redoStamp() refreshPanel() end)
    makeButton(win, "pp_clear", "Clear", 230, y, 58, 28, function() clearStamps() refreshPanel() end)
    p.autoBtn = makeButton(win, "pp_auto", "", 12, y + 32, PANEL_W - 24, 28, function()
        state.autoStamp = not state.autoStamp
        saveLater()
        refreshPanel()
    end)
    p.calibLabel = makeLabel(win, "pp_calib_text", "", 16, y + 66, PANEL_W - 32, 18, 12)
    -- which action bar slot the pack button presses (left click: next, the
    -- key shown is the one bound to it in game)
    p.dropBtn = makeButton(win, "pp_drop", "", 12, y + 152, PANEL_W - 24, 28, function()
        local list = barActions()
        local nextName = list[1] and list[1].name or ""
        for i, a in ipairs(list) do
            if a.name == state.dropAction then nextName = list[i + 1] and list[i + 1].name or "" end
        end
        state.dropAction = nextName
        saveLater()
        refreshPanel()
    end)
    p.onlyBtn = makeButton(win, "pp_only", "", 12, y + 88, PANEL_W - 24, 28, function()
        state.onlyCarrying = not state.onlyCarrying
        saveLater()
        refreshPanel()
    end)
    makeButton(win, "pp_reset", "Reset Ahead / Right (outline at your feet)", 12, y + 120, PANEL_W - 24, 28, function()
        state.forward, state.side = 0, 0
        refit()
        ui.calibText = "Outline at your feet: fit it with Ahead/Right +/-"
        note("Ahead / Right reset to 0")
        saveLater()
        refreshPanel()
    end)
    y = y + 120 + 34  -- below the pack button choice
    p.stampsLabel = makeLabel(win, "pp_stamps", "", 16, y + 34, PANEL_W - 32, 20, 13)
    makeLabel(win, "pp_help", "Blue crosses = free spots next to packs put down.", 16, y + 54, PANEL_W - 32, 18, 12)
    makeLabel(win, "pp_help2", "Green outline = put the next pack down now.", 16, y + 70, PANEL_W - 32, 18, 12)
    p.posLabel = makeLabel(win, "pp_pos", "", 16, y + 94, PANEL_W - 32, 18, 13)
    p.measureLabel = makeLabel(win, "pp_measure", "", 16, y + 112, PANEL_W - 32, 18, 13)
    win:Show(false)
end

-- Ruler: where you stand and how far from the last stamped pack, measured
-- along that pack (ahead / right) - for tuning the size by walking its edges.
local function refreshMeasure()
    local p = ui.p
    if not p or not (ui.panel.IsVisible and ui.panel:IsVisible()) then return end
    local px, py = playerPos()
    if not px then return end
    local _, _, pz = playerPos()
    p.posLabel:SetText(string.format("You: %.2f, %.2f  z %.1f, ground %.1f%s", px, py, pz,
        groundZ(pz), carrying() and "  (pack)" or ""))
    local s = state.stamps[#state.stamps]
    if not s then
        p.measureLabel:SetText("Stamp a pack to measure from it.")
        return
    end
    local dx, dy = px - s.x, py - s.y
    local fx, fy = math.cos(s.a), math.sin(s.a)
    p.measureLabel:SetText(string.format("From last stamp: %.2f m (ahead %.2f, right %.2f)",
        math.sqrt(dx * dx + dy * dy), dx * fx + dy * fy, dx * fy - dy * fx))
end

ui.refreshPanel = refreshPanel

local function togglePanel()
    if not ui.panel then createPanel() end
    refreshPanel()
    local open = ui.panel.IsVisible and ui.panel:IsVisible()
    ui.panel:Show(not open)
end

-- The small "Scarecrow field" window (F on the bar).
local FIELD_W, FIELD_H = 300, 196
local function createFieldWindow()
    local win = api.Interface:CreateEmptyWindow("pack_placer_field" .. idSuffix, "UIParent")
    win:SetExtent(FIELD_W, FIELD_H)
    local paper = win:CreateColorDrawable(0.93, 0.86, 0.69, 0.97, "background")
    paper:AddAnchor("TOPLEFT", win, 0, 0)
    paper:AddAnchor("BOTTOMRIGHT", win, 0, 0)
    win:RemoveAllAnchors()
    -- above the bar, or below it when there is no room
    local y = state.y - FIELD_H - 6
    win:AddAnchor("TOPLEFT", "UIParent", state.x, y >= 0 and y or state.y + 42)
    pcall(function() win:EnableDrag(true) end)
    win:SetHandler("OnDragStart", guarded(function() win:StartMoving() end))
    win:SetHandler("OnDragStop", guarded(function() win:StopMovingOrSizing() end))
    makeLabel(win, "pf_title", "Scarecrow field", 12, 8, FIELD_W - 50, 26, 18, ALIGN and ALIGN.CENTER)
    makeButton(win, "pf_close", "X", FIELD_W - 34, 6, 27, 27, function() win:Show(false) end)
    makeLabel(win, "pf_help", "Stand in the middle of the field:", 14, 38, FIELD_W - 28, 18, 13)
    makeButton(win, "pf_set8", "Set 8x8 here", 12, 58, 134, 28, function() setField(8) refreshPanel() end)
    makeButton(win, "pf_set16", "Set 16x16 here", 154, 58, 134, 28, function() setField(16) refreshPanel() end)
    makeLabel(win, "pf_help2", "Move the border by 1 m:", 14, 92, FIELD_W - 28, 18, 13)
    local moves = {{"N", 0, 1}, {"S", 0, -1}, {"W", -1, 0}, {"E", 1, 0}}
    for i, m in ipairs(moves) do
        makeButton(win, "pf_" .. m[1], m[1], 12 + (i - 1) * 40, 112, 36, 28, function()
            moveField(m[2], m[3])
            refreshPanel()
        end)
    end
    makeButton(win, "pf_remove", "Remove", 188, 112, 100, 28, function() removeField() refreshPanel() end)
    ui.fieldLabel = makeLabel(win, "pf_state", "", 14, 148, FIELD_W - 28, 18, 13)
    makeLabel(win, "pf_help3", "Shown with a pack on your back.", 14, 168, FIELD_W - 28, 18, 12)
    win:Show(false)
    ui.fieldWin = win
end

local function toggleFieldWindow()
    if not ui.fieldWin then createFieldWindow() end
    ui.fieldWin:Show(not isOpen(ui.fieldWin))
end

local function keyDown()
    local ok, down = pcall(function() return api.Input:IsControlKeyDown() end)
    return ok and down == true
end

-- Putting the pack down from the bar. Addons cannot cast a skill, but they
-- can press the game's own key actions (X2Hotkey, as ESC Menu does): put
-- the skill "Drop Trade Pack" (Skills - Basic) on an action bar slot and
-- choose that slot in the settings; the pack button then presses it.
-- Action names are not documented: these patterns are tried, and the valid
-- ones are listed with the key bound to them.
local BAR_PATTERNS = {"actionbar%d", "action_bar_slot%d", "shortcut_bar%d", "action_bar_1_%d", "actionbar_1_%d",
    "slot_bar_%d", "quickslot_bar_%d", "bar_slot%d", "main_bar_%d", "action_bar1_%d", "actionbar1_%d",
    "shortcut_slot_%d", "short_cut%d", "shortcut_key%d", "use_shortcut%d", "use_slot%d","action_bar_button%d", "actionbar_button%d", "action_bar_%d", "action_button%d",
    "action_button_%d", "action_slot%d", "action_slot_%d", "quickslot%d", "quick_slot%d", "quickslot_%d",
    "shortcut%d", "shortcut_%d", "shortcut_slot%d", "slot%d", "slot_%d", "hotkey%d", "skill_slot%d",
    "action%d", "action_%d", "bar1_button%d", "action_bar1_button%d", "action_bar_1_button%d",
    "first_action_bar_button%d", "main_action_bar_button%d", "left_action_bar_button%d",
    "right_action_bar_button%d", "second_action_bar_button%d", "third_action_bar_button%d",
    "fourth_action_bar_button%d", "action_bar_page1_button%d", "shortcut_bar_button%d",
    "quick_bar_button%d", "quickbar_button%d", "quickbar%d", "skill_bar_button%d", "skillbar%d"}

local function isAction(name)
    local ok, yes = pcall(function() return X2Hotkey:IsValidActionName(name) end)
    return ok and yes and true or false
end

local function keyOf(name)
    local key
    pcall(function() key = X2Hotkey:GetBindingUiEvent(name, 1) end)
    if type(key) ~= "string" or key == "" then
        pcall(function() key = X2Hotkey:GetOptionBindingUiEvent(name, 1) end)
    end
    return (type(key) == "string" and key ~= "") and key or nil
end

-- {name, key} of every action bar action found, once.
barActions = function()
    if ui.barActions then return ui.barActions end
    local list, found = {}, {}
    for _, pattern in ipairs(BAR_PATTERNS) do
        if isAction(pattern:format(1)) or isAction(pattern:format(2)) then
            local n = 0
            for i = 1, 60 do
                local name = pattern:format(i)
                if isAction(name) then
                    n = n + 1
                    list[#list + 1] = {name = name, key = keyOf(name)}
                end
            end
            found[#found + 1] = pattern:format(0):gsub("0$", "N") .. " x" .. n
        end
    end
    local shown = {}
    for i = 1, math.min(#list, 40) do shown[#shown + 1] = list[i].name .. "=" .. tostring(list[i].key) end
    probe("action bar actions: " .. (#found > 0 and table.concat(found, ", ") or "none")
        .. "; check toggle_bag: " .. tostring(isAction("toggle_bag"))
        .. (#shown > 0 and "; " .. table.concat(shown, " ") or ""))
    -- what an item slot widget can do, for later
    pcall(function()
        local mt = getmetatable(ui.button)
        local index = mt and mt.__index
        local names = {}
        if type(index) == "table" then
            for k in pairs(index) do
                local t = tostring(k)
                if t:find("Slot") or t:find("Skill") or t:find("Establish") or t:find("Action") or t:find("Use") then
                    names[#names + 1] = t
                end
            end
        end
        table.sort(names)
        probe("slot widget methods: " .. table.concat(names, " "))
    end)
    -- what the client's X2 objects offer (looking for a way to use a skill
    -- or an action bar slot)
    local X2NAMES = {"X2", "X2Hotkey", "X2Player", "X2Unit", "X2Bag", "X2Equipment", "X2Item", "X2Skill",
        "X2Ability", "X2Action", "X2ActionBar", "X2Cursor", "X2Interaction", "X2Doodad", "X2Specialty",
        "X2Store", "X2Map", "X2Camera", "X2Option", "X2Team", "X2Chat", "X2Addon", "X2Input", "X2World",
        "X2Time", "X2Util", "X2Mate", "X2Slave", "X2House", "X2Craft", "X2Trade", "X2Quest", "X2Locale"}
    local okEnv, env = pcall(function() return getfenv(1) end)
    if not okEnv then
        okEnv, env = pcall(function() return _G end)
        if not okEnv then env = nil end
    end
    if not env then probe("getfenv / _G are not available: X2 objects not listed") end
    local hasMeta = pcall(function() return getmetatable("") end)
    for _, name in ipairs(X2NAMES) do
        pcall(function()
            local obj = env and env[name]
            if obj == nil then return end
            local keys = {}
            pcall(function() for k in pairs(obj) do keys[#keys + 1] = tostring(k) end end)
            if #keys == 0 and hasMeta then
                pcall(function()
                    local mt = getmetatable(obj)
                    local index = mt and mt.__index
                    if type(index) == "table" then
                        for k in pairs(index) do keys[#keys + 1] = tostring(k) end
                    end
                end)
            end
            table.sort(keys)
            probe(name .. " (" .. type(obj) .. "): " .. (#keys > 0 and table.concat(keys, " ") or "no listable methods"))
        end)
    end
    if not hasMeta then probe("getmetatable is not available") end
    ui.barActions = list
    return list
end

actionTitle = function(name)
    if name == "" then return "nothing (choose a slot)" end
    local key = keyOf(name)
    return name .. (key and " [" .. key .. "]" or "")
end

local function putDown()
    if not carrying() then
        log("No trade pack on your back.")
        return
    end
    if state.dropAction == "" then
        if #barActions() == 0 then
            if not ui.putDownWarned then
                ui.putDownWarned = true
                log("The game does not let addons use skills: put the pack down with your own key. (Shown once.)")
            end
        else
            log("Put the skill 'Drop Trade Pack' (Skills - Basic) on an action bar slot, then choose that slot in the settings (right click this button).")
        end
        return
    end
    if not isAction(state.dropAction) then
        log("'" .. state.dropAction .. "' is not a game action: choose the slot again in the settings.")
        return
    end
    local ok, err = pcall(function() X2Hotkey:ExcuteActionHandler(state.dropAction) end)
    note("put down from the bar with '" .. state.dropAction .. "': " .. (ok and "sent" or tostring(err)))
end

local function setPackIcon()
    local icon = ui.button
    if not icon or not ui.iconSlot then return end
    if state.icon ~= "" then pcall(function() F_SLOT.SetIconBackGround(icon, state.icon) end) end
    pcall(function() icon:SetAlpha(carrying() and 1 or 0.55) end)
end
ui.setPackIcon = setPackIcon

-- The bar: [pack] [On] [<] then, unless folded: [shape] C U R O F * compass.
--   pack  left click: put the pack down; right click: settings
--   On    the outline and the grid on / off
--   <  >  fold / unfold the rest
--   [ ]   square outline and grid / ( ) round outline and honeycomb grid
--   C clear all stamps, U undo (newest first), R redo, O remove the oldest
--   F     scarecrow field: its border on the ground
--   *     settings
-- Ctrl + drag moves it.
local BAR_H, FOLDED_W, FULL_W = 36, 98, 420

local function createButton()
    local win = api.Interface:CreateEmptyWindow("pack_placer_bar" .. idSuffix, "UIParent")
    win:SetExtent(FULL_W, BAR_H)
    win:RemoveAllAnchors()
    win:AddAnchor("TOPLEFT", "UIParent", state.x, state.y)
    local bg = win:CreateColorDrawable(0, 0, 0, 0.45, "background")
    bg:AddAnchor("TOPLEFT", win, 0, 0)
    bg:AddAnchor("BOTTOMRIGHT", win, 0, 0)
    local function startMove()
        if keyDown() then win:StartMoving() end
    end
    local function stopMove()
        win:StopMovingOrSizing()
        local ok, x, y = pcall(function() return win:GetEffectiveOffset() end)
        if ok and tonumber(x) and tonumber(y) then
            state.x, state.y = tonumber(x), tonumber(y)
            saveLater()
        end
    end
    pcall(function() win:EnableDrag(true) end)
    win:SetHandler("OnDragStart", guarded(startMove))
    win:SetHandler("OnDragStop", guarded(stopMove))
    ui.bar = win

    -- the pack: an item slot with the picture of your pack
    local okSlot, b = pcall(function() return CreateItemIconButton("pack_placer_button" .. idSuffix, win) end)
    if okSlot and b then
        ui.iconSlot = true
        pcall(function() F_SLOT.ApplySlotSkin(b, b.back, SLOT_STYLE.BAG_DEFAULT) end)
    else
        b = api.Interface:CreateWidget("button", "pack_placer_button" .. idSuffix, win)
        pcall(function() api.Interface:ApplyButtonSkin(b, BUTTON_BASIC.DEFAULT) end)
        b:SetText("Pack")
    end
    b:SetExtent(32, 32)
    b:RemoveAllAnchors()
    b:AddAnchor("TOPLEFT", win, 2, 2)
    pcall(function() b:RegisterForClicks("LeftButton") end)
    pcall(function() b:RegisterForClicks("RightButton", false) end)
    b:SetHandler("OnClick", guarded(function(_, button)
        local kind = tostring(button or ""):lower()
        if kind:find("right", 1, true) or kind == "rbutton" then togglePanel() else putDown() end
    end))
    pcall(function() b:EnableDrag(true) end)
    pcall(function() b:SetHandler("OnDragStart", guarded(startMove)) end)
    pcall(function() b:SetHandler("OnDragStop", guarded(stopMove)) end)
    b:Show(true)
    ui.button = b
    setPackIcon()

    local function small(id, x, width, callback)
        local button = api.Interface:CreateWidget("button", id .. idSuffix, win)
        pcall(function() api.Interface:ApplyButtonSkin(button, BUTTON_BASIC.DEFAULT) end)
        button:SetExtent(width, 26)
        button:RemoveAllAnchors()
        button:AddAnchor("TOPLEFT", win, x, 5)
        button:SetHandler("OnClick", guarded(function()
            callback()
            refreshPanel()
        end))
        button:Show(true)
        return button
    end
    ui.onBtn = small("pack_placer_on", 36, 36, function()
        state.on = not state.on
        saveLater()
    end)
    ui.moreBtn = small("pack_placer_more", 74, 22, function()
        state.compact = not state.compact
        saveLater()
    end)
    local extras = {}
    ui.shapeBtn = small("pack_placer_shape", 100, 36, function()
        if state.shape == "square" then state.shape, state.grid = "circle", "hex"
        else state.shape, state.grid = "square", "square" end
        saveLater()
    end)
    extras[#extras + 1] = ui.shapeBtn
    local letters = {
        {"pack_placer_clear", "C", clearStamps},
        {"pack_placer_undo", "U", undoStamp},
        {"pack_placer_redo", "R", redoStamp},
        {"pack_placer_oldest", "O", dropOldest},
        {"pack_placer_fieldbtn", "F", function() toggleFieldWindow() end},
        {"pack_placer_gear", "*", function() togglePanel() end},
    }
    for i, l in ipairs(letters) do
        local button = small(l[1], 138 + (i - 1) * 28, 26, l[3])
        button:SetText(l[2])
        extras[#extras + 1] = button
    end
    ui.gear = extras[#extras]
    -- Compass: where the addon thinks you face (the pack goes there).
    local label = win:CreateChildWidget("label", "pack_placer_compass" .. idSuffix, 0, true)
    label:SetExtent(110, 24)
    label:RemoveAllAnchors()
    label:AddAnchor("TOPLEFT", win, 308, 6)
    pcall(function()
        label.style:SetAlign(ALIGN.LEFT)
        label.style:SetFontSize(15)
        label.style:SetColor(1, 0.9, 0.6, 1)
    end)
    label:Show(true)
    ui.compass = label
    extras[#extras + 1] = label
    ui.layoutBar = function()
        if ui.barCompact == state.compact then return end
        ui.barCompact = state.compact
        for _, w in ipairs(extras) do pcall(function() w:Show(not state.compact) end) end
        pcall(function() win:SetExtent(state.compact and FOLDED_W or FULL_W, BAR_H) end)
    end
    win:Show(true)
end

-- The game's interaction events (loading a vehicle, a stand, a trader) and
-- a few more that may tell where a pack went, written to the journal with
-- what they carry, at most LOG_EACH times each.
local WATCHED = {"INTERACTION_START", "INTERACTION_END", "NPC_INTERACTION_END", "SELL_SPECIALTY",
    "SPELLCAST_START", "SPELLCAST_STOP", "SPELLCAST_SUCCEEDED", "UNIT_EQUIPMENT_CHANGED",
    "GLIDER_MOVED_INTO_BAG", "BUILD_AREA_MSG", "SET_UI_MESSAGE", "DRAW_DOODAD_TOOLTIP",
    "CHAT_MSG_DOODAD", "DOODAD_PHASE_MSG", "SIM_DOODAD_MSG", "TARGET_CHANGED",
    "DYNAMIC_ACTION_BAR_SHOW", "DYNAMIC_ACTION_BAR_HIDE", "DYNAMIC_ACTION_EXECUTE", "BUBBLE_ACTION_BAR_SHOW"}
local INTERACTIONS = {INTERACTION_START = true, INTERACTION_END = true, NPC_INTERACTION_END = true,
    SELL_SPECIALTY = true}
local LOG_EACH = 25

local function short(v, depth)
    local t = type(v)
    if t == "table" then
        if (depth or 0) >= 1 then return "{...}" end
        local parts, n = {}, 0
        for k, x in pairs(v) do
            n = n + 1
            if n > 24 then parts[#parts + 1] = "..." break end
            parts[#parts + 1] = tostring(k) .. "=" .. short(x, (depth or 0) + 1)
        end
        table.sort(parts)
        return "{" .. table.concat(parts, " ") .. "}"
    elseif t == "string" then
        return "'" .. (#v > 60 and v:sub(1, 60) .. "..." or v) .. "'"
    end
    return tostring(v)
end

local function onGameEvent(event, ...)
    local ms = nowMs()
    if event == "SPELLCAST_START" then
        local name, _, unit = ...
        if unit == nil or unit == "player" then lastCast = {name = tostring(name), ms = ms} end
    end
    if INTERACTIONS[event] then
        lastInteractMs = ms
        -- the stamp of a pack that just left your back was not on the ground
        local la = ui.lastAuto
        if la and la.ms and not la.sure and ms - la.ms < 1500 then
            for i, s in ipairs(state.stamps) do
                if s == la.stamp then
                    table.remove(state.stamps, i)
                    note(event .. " right after the pack left your back: its stamp removed")
                    saveLater()
                    refreshPanel()
                    break
                end
            end
            ui.lastAuto = nil
        end
    end
    ui.eventCounts = ui.eventCounts or {}
    local n = (ui.eventCounts[event] or 0) + 1
    ui.eventCounts[event] = n
    if n > LOG_EACH then return end
    local packed, last, args = {...}, 0, {}
    for i in pairs(packed) do if type(i) == "number" and i > last then last = i end end
    for i = 1, math.min(last, 10) do args[#args + 1] = short(packed[i]) end
    note(string.format("event %s (%s): %s", event, carrying() and "pack" or "no pack", table.concat(args, " | ")))
end

local function createListener()
    local listener = api.Interface:CreateEmptyWindow("pack_placer_events" .. idSuffix, "UIParent")
    listener:SetHandler("OnEvent", guarded(function(_, event, ...) onGameEvent(event, ...) end, true))
    local failed = {}
    for _, event in ipairs(WATCHED) do
        if not pcall(function() listener:RegisterEvent(event) end) then failed[#failed + 1] = event end
    end
    if #failed > 0 then note("events not registered: " .. table.concat(failed, " ")) end
    ui.listener = listener
end

-- ============================================================ loop

local function onUpdate()
    if not alive then return end
    local ms = nowMs()
    track(ms)
    draw()
    if ms - (ui.measureMs or 0) >= 200 then
        ui.measureMs = ms
        refreshMeasure()
        if isOpen(ui.fieldWin) then refreshPanel() end
        -- Turning with A / D moves the camera but not you: the facing from
        -- your last step may be stale, a step forward fixes it.
        ui.turned = nil
        if state.heading == "walk" and ui.walkCam then
            local px, py, pz = playerPos()
            local cam = px and cameraAngle(px, py, pz)
            if cam then
                local d = math.abs((cam - ui.walkCam + math.pi) % (2 * math.pi) - math.pi)
                if math.deg(d) > C.TURNED then ui.turned = math.floor(math.deg(d) + 0.5) end
            end
        end
        if ui.compass then
            local text = compass(angle) .. (ui.turned and " ? step" or "")
            if text ~= ui.compassText then
                ui.compassText = text
                ui.compass:SetText(text)
                pcall(function()
                    if ui.turned then ui.compass.style:SetColor(1, 0.35, 0.3, 1)
                    else ui.compass.style:SetColor(1, 0.9, 0.6, 1) end
                end)
            end
        end
    end
    if dirty and saveAtMs and ms >= saveAtMs then writeNow() end
    if debugDirty and ms - debugWriteMs >= 3000 then
        debugDirty, debugWriteMs = false, ms
        pcall(api.File.Write, api.File, DEBUG_FILE, {probe = probeLines, lines = debugLines})
    end
end

local function OnLoad()
    idSuffix = "_" .. tostring(nowMs())
    instanceId = addon.version .. idSuffix
    pcall(api.File.Write, api.File, OWNER_FILE, {owner = instanceId})
    load()
    if not X2Util or not X2Util.ConvertWorldToScreen then
        log("X2Util:ConvertWorldToScreen is missing: the outline cannot be drawn.")
    end
    local ok, err = pcall(createDots)
    if not ok then log("Dots failed: " .. tostring(err)) return end
    ok, err = pcall(createButton)
    if not ok then log("Button failed: " .. tostring(err)) end
    ok, err = pcall(createListener)
    if not ok then note("Listener failed: " .. tostring(err)) end
    pcall(barActions)
    refreshPanel()
    api.On("UPDATE", guarded(onUpdate, true))
    pcall(describePlayer)
    log(addon.version .. " loaded. Pack picture: put down (right click: settings); Ctrl+drag: move.")
end

local function OnUnload()
    alive = false
    api.On("UPDATE", function() end)
    hideDots()
    pcall(function() ui.bar:Show(false) end)
    pcall(function() ui.panel:Show(false) end)
    pcall(function() ui.fieldWin:Show(false) end)
    if dirty then writeNow() end
end

addon.OnLoad = OnLoad
addon.OnUnload = OnUnload
addon.OnSettingToggle = guarded(function() togglePanel() end)

return addon
