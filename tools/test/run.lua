-- Runs the package's scripts against the stand-in for Mudlet in
-- mudlet_stub.lua, and checks what they do to a small map: which rooms get
-- locked, weighted and drawn, what a walk and showpath do step by step, and
-- how much of the map each of those reads. From anywhere:
--
--   lua5.1 tools/test/run.lua
--
-- It exits non-zero if any check fails. It cannot show Qt rendering, live GMCP
-- framing or Mudlet's own pathfinder: the map, the pathfinder and the events
-- are the stand-in's.

local HERE = arg[0]:match("^(.*)/[^/]*$") or "."
dofile(HERE .. "/mudlet_stub.lua")

local ROOT = HERE .. "/../../src/scripts/"

local function readjson(path)
    local file = assert(io.open(path))
    local text = file:read("*a")
    file:close()
    return yajl.to_value(text)
end

-- The scripts in the order the package runs them: the order src/scripts/
-- scripts.json lists them in, a folder's own script before the scripts in it.
local function loadpackage()
    for _, entry in ipairs(readjson(ROOT .. "scripts.json")) do
        if entry.isFolder == "yes" then
            if entry.script and entry.script ~= "" then
                assert(loadstring(entry.script, entry.name))()
            end
            for _, child in ipairs(readjson(ROOT .. entry.name .. "/scripts.json")) do
                assert(child.isFolder ~= "yes", "nested folder " .. child.name)
                dofile(ROOT .. entry.name .. "/" .. child.name .. ".lua")
            end
        else
            dofile(ROOT .. entry.name .. ".lua")
        end
    end
    STUB.runtimers()
end

local failures, passes = 0, 0
local function check(cond, what)
    if cond then passes = passes + 1 else failures = failures + 1; print("FAIL: " .. what) end
end

-- What the mapper printed without its colours and with its wrapped lines
-- joined, so a message is found wherever a line happened to break it
local function said()
    return (STUB.text():gsub("<%d+,%d+,%d+>", ""):gsub("%s+", " "))
end

-- A 3x3 grid of rooms in area "Town", two biomes, exits both ways
local function buildtown()
    STUB.newmap()
    local town = addAreaName("Town")
    local id = 0
    local grid = {}
    for y = 1, 3 do
        for x = 1, 3 do
            id = id + 1
            addRoom(id); setRoomArea(id, town); setRoomCoordinates(id, x, y, 0); setRoomName(id, "Room " .. id)
            setRoomUserData(id, "biome", (x == 1) and "Road" or "Forest")
            setRoomUserData(id, "biome_symbol", (x == 1) and "=" or "T")
            grid[y * 10 + x] = id
        end
    end
    for y = 1, 3 do
        for x = 1, 3 do
            local a = grid[y * 10 + x]
            if grid[y * 10 + x + 1] then setExit(a, grid[y * 10 + x + 1], "east"); setExit(grid[y * 10 + x + 1], a, "west") end
            if grid[(y + 1) * 10 + x] then setExit(a, grid[(y + 1) * 10 + x], "north"); setExit(grid[(y + 1) * 10 + x], a, "south") end
        end
    end
    return town
end

local function gmcpfor(id, extra)
    local r = STUB.map.rooms[id]
    gmcp = gmcp or {}
    gmcp.Room = { Info = {
        Basic = { id = id, name = r and r.name or ("Room " .. id), area = "Town zone", area_name = "Town",
            coordinates = r and string.format("Town zone, %d, %d, %d", r.x, r.y, r.z) or nil,
            environment = r and r.data.biome or "Road", biome_symbol = r and r.data.biome_symbol or "=", details = {} },
        Exits = {},
    } }
    if r then
        for long, to in pairs(r.exits) do gmcp.Room.Info.Exits[long] = { room_id = to } end
    end
    for k, v in pairs(extra or {}) do gmcp.Room.Info.Basic[k] = v end
end

---------------------------------------------------------------------------
print("== first load: map without records")
local town = buildtown()
loadpackage()
raiseEvent("sysLoadEvent")
STUB.runtimers()
check(mapper.optionsloaded == true, "options loaded after sysLoadEvent")
check(STUB.map.data.mapper_roomchars ~= nil, "room-char record written")
check(STUB.map.data.mapper_terrain ~= nil, "terrain record written")
check(STUB.map.data.mapper_locks ~= nil, "lock record written")
check(STUB.map.rooms[1].char == "", "poi mode hides road symbol")
check(STUB.c("getRooms") == 1, "one fused pass over the rooms, got " .. STUB.c("getRooms"))

print("== map opened: records match, nothing redone")
STUB.reset_counts()
raiseEvent("mapOpenEvent"); raiseEvent("sysMapDownloadEvent")
STUB.runtimers()
check(STUB.c("raise:mapper map reloaded") == 1, "two map events coalesce into one reload, got " .. STUB.c("raise:mapper map reloaded"))
check(STUB.c("getRooms") == 0, "no full pass on a matching map")
check(STUB.c("lockRoom") == 0, "no relock on a matching map, got " .. STUB.c("lockRoom"))
check(STUB.c("setRoomWeight") == 0 and STUB.c("setRoomChar") == 0, "no weight or char writes")

print("== roomchar all: only the biomes that change are redrawn")
STUB.reset_counts()
mapper.settings:setOption("roomchar", "all")
check(STUB.map.rooms[1].char == "=" and STUB.map.rooms[2].char == "T", "all mode draws both symbols")
check(STUB.c("getRooms") == 0, "mode change does not read every room")
mapper.settings:setOption("roomchar", "biome")
check(STUB.map.rooms[1].char == "=", "biome mode keeps road symbol")
STUB.reset_counts()
mapper.settings:setOption("roomchar", "biome")
check(STUB.c("setRoomChar") == 0, "same mode again changes nothing")

print("== terrain: weighting forest touches forest rooms only")
STUB.reset_counts()
local changed = mapper.setterrainweight("forest", 5)
check(changed == 6, "six forest rooms reweighed, got " .. tostring(changed))
check(STUB.map.rooms[2].weight == 5 and STUB.map.rooms[1].weight == 1, "forest 5, road 1")
check(STUB.c("getRooms") == 0, "no full pass for a weight change")
mapper.settings:setOption("safewalk", "on")
check(STUB.map.rooms[1].weight == 1 and STUB.map.rooms[2].weight == 5, "safewalk: road safe, forest stays 5 (cost 5)")
mapper.settings:setOption("safewalkcost", 9)
check(STUB.map.rooms[2].weight == 9, "safewalkcost 9 raises unsafe forest to 9")
mapper.settings:setOption("safewalk", "off")
check(STUB.map.rooms[2].weight == 5, "safewalk off drops forest back to its own 5")
check(mapper.clearterrainweights() == 6, "clearing weights resets six rooms")
check(STUB.map.rooms[2].weight == 1, "forest back to 1")

print("== area lock: rooms locked, record kept, reload does nothing")
STUB.reset_counts()
mapper.lockArea("Town", true, true)
check(STUB.map.rooms[5].locked, "rooms of a locked area are locked")
check(mapper.arealocked(town), "area recorded as locked")
STUB.reset_counts()
mapper.syncmap()
check(STUB.c("lockRoom") == 0, "sync after lock does nothing, got " .. STUB.c("lockRoom"))
-- the options file says unlocked while the map says locked: sync takes it off
mapper.locked = {}
mapper.syncmap()
check(not STUB.map.rooms[5].locked, "sync unlocks an area no longer locked")
mapper.lockArea(town, true, true)

print("== mapping a new room into a locked area locks it")
gmcpfor(10, { name = "New room", coordinates = "Town zone, 4, 1, 0", environment = "Forest", biome_symbol = "T" })
gmcp.Room.Info.Exits = { west = { room_id = 3 } }
mapper.onroom()
check(roomExists(10), "room 10 created from coordinates")
check(STUB.map.rooms[10].area == town, "filed under Town")
check(STUB.map.rooms[10].locked == true, "locked like the rest of its area")
check(STUB.map.rooms[10].data.Zone == "Town zone" and STUB.map.rooms[10].data.Area == "Town", "origin stored")
check(STUB.map.rooms[10].data.indoors == nil and STUB.map.rooms[10].data.outdoors == nil,
    "a room the game does not call indoors carries neither flag")
check(STUB.map.rooms[10].exits.west == 3, "exit linked")
mapper.lockArea(town, false, true)

print("== arriving before settings load defers the room, sync settles it")
mapper.setterrainweight("forest", 4)
mapper.optionsloaded = false
setRoomWeight(2, 1)
gmcpfor(2)
mapper.onroom()
check(STUB.map.rooms[2].weight == 1, "weight left alone before settings load")
check(mapper.pendingrooms and mapper.pendingrooms[2], "room 2 queued")
mapper.optionsloaded = true
mapper.syncmap()
check(STUB.map.rooms[2].weight == 4, "queued room weighed once settings are in, got " .. STUB.map.rooms[2].weight)
mapper.clearterrainweights()

print("== walking: one step repaints two rooms; skipping ahead carries on")
mapper.currentroom = 1
gmcpfor(1); mapper.onroom()
STUB.sent = {}
mapper.gotoRoom(9)
STUB.runtimers()
check(mapper.autowalking, "walk started")
check(#mapper.speedWalkPath == 4, "path of 4 rooms, got " .. #mapper.speedWalkPath)
local first = mapper.speedWalkPath[1]
STUB.reset_counts()
gmcpfor(first); mapper.onroom(); STUB.runtimers()
check(mapper.speedWalkCounter == 2, "counter moved to 2")
check(STUB.c("setRoomBorderColor") == 1 and STUB.c("clearRoomBorderColor") == 1, "one room painted, one cleared: got "
    .. STUB.c("setRoomBorderColor") .. "/" .. STUB.c("clearRoomBorderColor"))
-- land two rooms further on than expected
local third = mapper.speedWalkPath[3]
STUB.reset_counts()
gmcpfor(third); mapper.onroom(); STUB.runtimers()
check(mapper.speedWalkCounter == 4, "skipped ahead to counter 4, got " .. mapper.speedWalkCounter)
check(STUB.c("getPath") == 0, "no new search for a room on the path")
gmcpfor(9); mapper.onroom(); STUB.runtimers()
check(not mapper.autowalking, "arrived and stopped")
check(next(mapper.highlightedPathRooms) == nil, "highlight cleared at the end")
check(STUB.map.data.mapper_highlights == "0", "map marked clean, got " .. tostring(STUB.map.data.mapper_highlights))

print("== showpath by hand follows its route without searching")
gmcpfor(1); mapper.onroom()
mapper.echoPath(1, 9)
local route = mapper.showPathRoute
check(route and #route.rooms == 4, "route kept")
STUB.reset_counts()
gmcpfor(route.rooms[1]); mapper.onroom()
gmcpfor(route.rooms[2]); mapper.onroom()
check(STUB.c("getPath") == 0, "no search while on the route, got " .. STUB.c("getPath"))
check(mapper.showPathRoute.first == 3, "route position advanced")
-- step off the route
local off = STUB.map.rooms[1].exits.east == route.rooms[1] and 4 or 2
gmcpfor(off); mapper.onroom()
check(STUB.c("getPath") == 1, "one search after leaving the route")
gmcpfor(9); mapper.onroom()
check(mapper.showPathDestination == nil, "arrival clears showpath")

print("== cache: goto <area> reuses the nearest way in")
local far = addAreaName("Far")
addRoom(20); setRoomArea(20, far); setRoomName(20, "Far gate"); setExit(9, 20, "up"); setExit(20, 9, "down")
raiseEvent("mapper updated map")
gmcpfor(1); mapper.onroom()
STUB.reset_counts()
mapper.gotoAreaID(far)
check(STUB.c("getPath") == 1, "one search for one border room, walk reuses it: got " .. STUB.c("getPath"))
check(mapper.autowalking and mapper.speedWalkPath[#mapper.speedWalkPath] == 20, "walking to the gate")
mapper.stop()
STUB.reset_counts()
mapper.getAreaBorders(far); mapper.getAreaBorders(far)
check(STUB.c("getAllRoomEntrances") == 0, "borders cached until the map changes")

print("== tags: symbol beats biome; listing and migration")
mapper.tagroom("inn", "5")
mapper.tagsymbol("inn", "I")
check(STUB.map.rooms[5].char == "I", "tag symbol drawn")
check(table.concat(mapper.roomtags(5), ",") == "inn", "roomtags")
mapper.untagroom("inn", "5")
check(STUB.map.rooms[5].char == "T", "biome symbol back after untag (biome mode)")
STUB.clearout()
mapper.echoAreaRooms(town)
check(STUB.text():find("10 rooms") ~= nil, "area listing counts all rooms")

print("== biome colours: one environment per colour, before Game.Info too")
-- The game sends Room before Game.Info on login, so the first room is entered
-- with no Game.Info at all
gmcp.Game = nil
mapper.buildBiomeColorLookup()
check(mapper.getBiomeEnvId("#708090") == mapper.envids.Road, "road's colour gets road's id with no Game.Info")
check(mapper.getBiomeEnvId("8a2be2") == mapper.envids.Post, "post office's colour gets post's id, in any case")
check(mapper.getBiomeEnvId("#73554A") == mapper.envids.Underground and mapper.getBiomeEnvId("#000000") == mapper.envids.Aether,
    "underground and aether have ids of their own")
check(mapper.getBiomeEnvId("#782323") ~= mapper.envids.Unexplored, "no biome colour lands on unexplored")
local ownid = true
for id, c in pairs(mapper.colorcodes) do
    if id ~= mapper.envids.Unexplored and mapper.getBiomeEnvId(string.format("#%02X%02X%02X", c[1], c[2], c[3])) ~= id then
        ownid = false
    end
end
check(ownid, "every package colour comes back as its own id")
local newcolour = mapper.getBiomeEnvId("#123456")
check(newcolour == mapper.getBiomeEnvId("123456") and newcolour ~= mapper.getBiomeEnvId("#123457"),
    "a colour the package lacks gets an id of its own")
check(mapper.getBiomeEnvId("#12345") == nil and mapper.getBiomeEnvId(nil) == nil, "no id for what is not a colour")
gmcp.Game = { Info = { biome_colors = { road = "#707070" } } }
mapper.buildBiomeColorLookup()
check(mapper.getBiomeEnvId("#707070") == mapper.envids.Road, "a colour Game.Info gives a biome gets that biome's id")
check(mapper.getBiomeEnvId("#708090") == mapper.envids.Road, "the package's colour for it still does")
gmcp.Game = nil
mapper.buildBiomeColorLookup()

mapper.settings:setOption("showmappingmessages", "on", true)
-- A room an earlier version put on an id it numbered for that session, which
-- still has the room's colour
setCustomEnvColor(1000, 112, 128, 144, 255)
setRoomEnv(1, 1000)
STUB.clearout(); STUB.reset_counts()
gmcpfor(1, { biome_color = "#708090" }); mapper.onroom()
check(STUB.map.rooms[1].env == mapper.envids.Road, "a room on an old id moves to its biome's")
check(not STUB.text():find("Updated room color"), "in the colour it already had, nothing is said")
check(STUB.c("setCustomEnvColor") == 0, "a package colour is not set again")
-- The same, where a later session gave that id another colour
setRoomEnv(2, 1000)
STUB.clearout()
gmcpfor(2, { biome_color = "#006400" }); mapper.onroom()
check(STUB.map.rooms[2].env == mapper.envids.Forest, "a room on a recoloured old id moves to its biome's")
check(STUB.text():find("Updated room color to #006400") ~= nil, "a colour that changes is reported")
STUB.clearout()
gmcpfor(2, { biome_color = "#006400" }); mapper.onroom()
check(not STUB.text():find("Updated room color"), "nothing to report the second time")
-- A biome newer than the package
STUB.clearout(); STUB.reset_counts()
gmcpfor(3, { biome_color = "#123456" }); mapper.onroom()
local drawn = STUB.map.envcolours[STUB.map.rooms[3].env]
check(STUB.map.rooms[3].env == newcolour and drawn and drawn[1] == 0x12 and drawn[2] == 0x34 and drawn[3] == 0x56,
    "a new colour is drawn in itself")
check(STUB.c("setCustomEnvColor") == 1, "its colour set once, as the room is put on it")
STUB.reset_counts()
gmcpfor(3, { biome_color = "#123456" }); mapper.onroom()
check(STUB.c("setCustomEnvColor") == 0, "and not again on the next arrival")
check(mapper.envname(newcolour) == "#123456" and mapper.envname(mapper.envids.Post) == "Post",
    "look names a package id and a colour's id")
-- A room made in a colour the package lacks
gmcpfor(11, { name = "Odd room", coordinates = "Town zone, 4, 2, 0", environment = "Crystal", biome_color = "#ABCDEF" })
gmcp.Room.Info.Exits = { west = { room_id = 6 } }
mapper.onroom()
local made = STUB.map.rooms[11]
drawn = made and STUB.map.envcolours[made.env]
check(made and made.env == mapper.getBiomeEnvId("#ABCDEF") and drawn and drawn[1] == 0xAB and drawn[3] == 0xEF,
    "a room made in a new colour is drawn in it")
mapper.settings:setOption("showmappingmessages", "off", true)

print("== map deleted by reset writes fresh records")
mapper.commands.reset(); mapper.commands.reset()
check(STUB.map.data.mapper_terrain ~= nil and STUB.map.data.mapper_locks ~= nil, "records on the empty map")


print("== second profile: map opens before settings load, old map with stale highlight and features")
STUB.newmap()
local t2 = buildtown()
setRoomUserData(4, "showpath", "1"); setRoomBorderColor(4, 1, 2, 3)
lockRoom(7, true) -- a lock the old relock would have taken off
setMapUserData("mapFeatures", yajl.to_string({ ["Post Office"] = "P" }))
setRoomUserData(6, "feature-Post Office", "true")
STUB.files["/home/mapper.options.lua"] = { options = { roomchar = "all" }, locked_areas = {}, terrain = { road = 3 } }
mapper = nil
STUB.handlers = {}
loadpackage()
STUB.reset_counts()
raiseEvent("mapOpenEvent"); STUB.runtimers()
check(STUB.c("lockRoom") == 0 and STUB.c("setRoomWeight") == 0, "nothing synced before settings load")
check(STUB.map.rooms[6].data["tag-post-office"] == "1", "feature migrated to a tag")
check(mapper.pendingrooms and mapper.pendingrooms[6], "migrated room waits for settings")
raiseEvent("sysLoadEvent"); STUB.runtimers()
check(STUB.map.rooms[1].weight == 3, "road weighted 3 from the options file")
check(STUB.map.rooms[1].char == "=", "roomchar all from the options file")
check(STUB.map.rooms[6].char == "P", "migrated tag symbol drawn")
check(STUB.map.rooms[4].border == nil and STUB.map.rooms[4].data.showpath == nil, "stale highlight cleared")
check(STUB.map.rooms[7].locked == false, "first sync of a map with no record clears foreign room locks")
check(STUB.map.data.mapper_highlights == "0", "map marked clean")
STUB.reset_counts()
mapper.clearStalePathHighlights()
check(STUB.c("searchRoomUserData") == 0, "clean map is not searched again")

print("== listings are capped")
for i = 100, 160 do addRoom(i); setRoomArea(i, t2); setRoomName(i, "Lane " .. i) end
STUB.clearout()
mapper.echoAreaRooms(t2)
check(STUB.text():find("30 of 70 rooms shown") ~= nil, "area listing capped at 30 of 70")
STUB.clearout()
mapper.roomFind("Lane")
check(STUB.text():find("30 of 61 rooms shown") ~= nil, "find capped at 30 of 61")
STUB.clearout()
mapper.roomlook("Lane")
check(STUB.text():find("30 of 61 rooms shown") ~= nil, "look by name capped too")


print("== a different map loads: its own tags draw, not the last map's")
STUB.newmap()
local t3 = buildtown()
setMapUserData("tags", yajl.to_string({ market = "M" }))
setRoomUserData(5, "tag-market", "1")
raiseEvent("sysMapDownloadEvent"); STUB.runtimers()
check(STUB.map.rooms[5].char == "M", "new map's tag symbol drawn on its first sync, got '" .. STUB.map.rooms[5].char .. "'")


print("== an update's first moment: moving maps nothing and prints no error")
loadpackage()
check(mapper.settings == nil and not mapper.optionsloaded, "the new instance has no settings yet")
STUB.clearout()
gmcpfor(30, { name = "Update room", coordinates = "Town zone, 9, 9, 0", environment = "Road", biome_symbol = "=" })
mapper.onroom()
check(not STUB.text():find("Oops"), "no error while the settings load")
check(not roomExists(30), "the room waits for the settings")
mapper.reload()
mapper.onroom()
check(roomExists(30), "mapped when next entered")

print("== reset forgets the deleted map's tags")
check(mapper.istag("market"), "the map's tag is known before the reset")
mapper.commands.reset(); mapper.commands.reset()
check(not mapper.istag("market") and next(mapper.loadtags()) == nil, "no tags after the reset")

print("== deleting an area from the area list takes its rooms, on the second click")
local t4 = buildtown()
local camp = addAreaName("Camp")
addRoom(20); setRoomArea(20, camp); setRoomCoordinates(20, 1, 1, 0); setRoomName(20, "Camp room")
mapper.regenerateareas()
mapper.lockArea(camp, true, true)
local function lockedinmap(area)
    for _, id in ipairs(yajl.to_value(STUB.map.data.mapper_locks).areas) do
        if id == area then return true end
    end
    return false
end
check(lockedinmap(camp), "the map records the camp as locked")
STUB.clearout()
local listed, why = pcall(mapper.commands.area.list)
check(listed and STUB.text():find("Delete") ~= nil, "the area list prints a Delete link: " .. tostring(why))
check(mapper.arearoomcount(camp) == 1, "the list counted the camp's one room")
STUB.clearout()
listed, why = pcall(mapper.commands.area.list, "camp")
check(listed and STUB.text():find("Camp") ~= nil and not STUB.text():find("Town"), "the filtered list too: " .. tostring(why))
STUB.clearout()
mapper.commands.area.delete(camp)
check(roomExists(20) and mapper.areaname(camp) == "Camp", "the first click leaves the area and its room")
check(mapper.pendingAreaDelete.id == camp and STUB.text():find("Delete it") ~= nil, "it warns, with a link to confirm")
mapper.commands.area.delete(t4)
check(roomExists(5) and mapper.pendingAreaDelete.id == t4, "a click on another area's Delete warns about that one instead")
mapper.commands.area.delete(tostring(camp))
check(roomExists(20) and mapper.pendingAreaDelete.id == camp, "so the camp's next click only warns again")
STUB.files["/home/mapper.options.lua"] = nil
STUB.clearout()
mapper.commands.area.delete(camp)
check(not roomExists(20) and mapper.areaname(camp) == nil and getAreaTable()["Camp"] == nil,
    "the second click deletes the area and its room")
check(mapper.locked[camp] == nil and not lockedinmap(camp), "its lock is gone from the settings and the map")
check(STUB.files["/home/mapper.options.lua"] ~= nil, "and the settings file is saved without it")
check(mapper.pendingAreaDelete == nil, "nothing is left waiting for a click")
check(STUB.text():find("Deleted area 'Camp' and its 1 room%.") ~= nil, "it says what went")
check(roomExists(5) and mapper.arearoomcount(t4) == 9, "the other area is untouched")
check(mapper.arearoomcount(camp) == 0, "the deleted area's room count is not the one cached before")
STUB.clearout()
local gone, err = pcall(mapper.commands.area.delete, camp)
check(gone and STUB.text():find("There is no area with ID " .. camp) ~= nil and mapper.pendingAreaDelete == nil,
    "a click on a deleted area's link only says so: " .. tostring(err))
-- Mudlet gives a freed ID to the next area made, so a warning left unconfirmed
-- is about a name as well as an ID
mapper.commands.area.delete(t4)
STUB.map.areas[t4] = "Not Town"
mapper.regenerateareas()
mapper.commands.area.delete(t4)
check(roomExists(5) and mapper.pendingAreaDelete.name == "Not Town", "an area that took over the ID only gets the warning")
mapper.commands.reset(); mapper.commands.reset()
check(mapper.pendingAreaDelete == nil, "a map reset drops the warning with the areas it was about")

print("== a stable is a point of interest in its own colour")
check(mapper.isPOI("Stable"), "the game's stable biome gets its symbol drawn in poi mode")
check(mapper.getBiomeEnvId("#E8A33D") == mapper.envids.Stable, "the stable colour gets the stable environment")
check(mapper.issafebiome("Stable") and mapper.issafebiome("City"), "stables and town streets are safe before the game says so")

print("== a map deleted behind the mapper's back: new rooms go in the area made again")
-- Deleting the map from Mudlet's preferences raises no event, so the next room
-- arrives with the mapper still knowing the old map's areas and tags
buildtown()
setMapUserData("tags", yajl.to_string({ well = "W" }))
raiseEvent("sysMapDownloadEvent"); STUB.runtimers()
check(mapper.areaidbyname("Town") ~= nil and mapper.istag("well"), "the old map's area and tag are known")
STUB.newmap()
mapper.settings:setOption("showmappingmessages", "on", true)
STUB.clearout(); STUB.reset_counts()
gmcpfor(50, { name = "Market Street", coordinates = "Town zone, 2, 2, 0" })
gmcp.Room.Info.Exits = { east = { room_id = 51 } }
mapper.onroom()
local remade = getAreaTable()["Town"]
check(roomExists(50) and remade ~= nil and getRoomArea(50) == remade,
    "the room is filed in Town made again, got area " .. tostring(roomExists(50) and getRoomArea(50)))
check(roomExists(51) and getRoomArea(51) == remade, "a room made from its exits is in it too")
check(said():find("Created room 50 at 2,2,0 in Town.", 1, true) ~= nil, "the room's creation is reported")
check(not said():find("Moved room into area", 1, true), "no move is reported")
STUB.runtimers()
check(STUB.c("raise:mapper map reloaded") == 1, "the map is redone once, got " .. STUB.c("raise:mapper map reloaded"))
check(not mapper.istag("well"), "the deleted map's tag is forgotten")
mapper.settings:setOption("showmappingmessages", "off", true)

print("== an area made in Mudlet's map window is used, not made twice")
local inn = addAreaName("Inn")
gmcpfor(52, { name = "Taproom", area = "Inn zone", area_name = "Inn", coordinates = "Inn zone, 0, 0, 0" })
mapper.onroom()
local inns = 0
for _, name in pairs(STUB.map.areas) do if name == "Inn" then inns = inns + 1 end end
check(inns == 1, "one area named Inn, got " .. inns)
check(roomExists(52) and getRoomArea(52) == inn, "the room is mapped into it")

print("== autocreateareas off: a new room goes in the Default Area and no area is made")
local autocreate = mapper.settings.autocreateareas
mapper.settings:setOption("autocreateareas", false, true)
mapper.settings:setOption("showmappingmessages", "on", true)
STUB.newmap()
STUB.clearout()
gmcpfor(53, { name = "Lonely room", coordinates = "Town zone, 0, 0, 0" })
mapper.onroom()
check(roomExists(53) and getRoomArea(53) == -1, "the room is mapped, in the Default Area")
check(getAreaTable()["Town"] == nil, "no area is made")
check(roomExists(53) and STUB.map.rooms[53].data.Area == "Town", "the room keeps the area the game named")
check(roomExists(53) and STUB.map.rooms[53].data.Zone == "Town zone", "and its zone")
check(said():find("Created room 53 at 0,0,0 in the Default Area, as there is no area 'Town' on the map.", 1, true) ~= nil,
    "it says where the room went")
STUB.runtimers()
-- The same for an area the mapper has never known
gmcpfor(54, { name = "Heath", area = "Wilds zone", area_name = "Wilds", coordinates = "Wilds zone, 5, 5, 0" })
mapper.onroom()
check(roomExists(54) and getRoomArea(54) == -1 and getAreaTable()["Wilds"] == nil,
    "a room in an area the map never had is mapped without making it")
mapper.settings:setOption("showmappingmessages", "off", true)
mapper.settings:setOption("autocreateareas", autocreate, true)

print("== a room is indoors by a key it carries, and outdoors by carrying none")
buildtown()
raiseEvent("sysMapDownloadEvent"); STUB.runtimers()
mapper.settings:setOption("showmappingmessages", "on", true)
-- One plain arrival first, so the room's origin is recorded and the next one
-- reports only what its flag does
gmcpfor(5); mapper.onroom(); STUB.runtimers()
local data5 = STUB.map.rooms[5].data
check(data5.indoors == nil and data5.outdoors == nil, "a room the game does not call indoors carries neither key")
STUB.clearout(); STUB.reset_counts()
gmcpfor(5, { details = { "indoors" } }); mapper.onroom(); STUB.runtimers()
check(data5.indoors == "y" and data5.outdoors == nil, "a room the game calls indoors is marked indoors, and not outdoors")
check(said():find("Updated room to be indoors.", 1, true) ~= nil, "the change is reported: " .. said())
check(STUB.c("raise:mapper updated map") == 0, "and is no change to the map's shape, got " .. STUB.c("raise:mapper updated map"))
STUB.clearout()
mapper.roomlook(5)
check(said():find("indoors", 1, true) ~= nil, "mapper look shows the room as indoors: " .. said())
STUB.clearout()
gmcpfor(5); mapper.onroom(); STUB.runtimers()
check(data5.indoors == nil and data5.outdoors == nil, "a room no longer indoors loses the key and gets no outdoors one")
check(said():find("Updated room to be outdoors.", 1, true) ~= nil, "that is reported too: " .. said())
-- A room an earlier version marked indoors, which the game no longer calls so
setRoomUserData(4, "indoors", "y")
gmcpfor(4); mapper.onroom(); STUB.runtimers()
check(STUB.map.rooms[4].data.indoors == nil and STUB.map.rooms[4].data.outdoors == nil, "an indoors key the game does not back goes")
-- A room of a map made by an earlier version, which marked every room the game
-- did not call indoors as outdoors
gmcpfor(6); mapper.onroom(); STUB.runtimers()
setRoomUserData(6, "outdoors", "y")
STUB.clearout(); STUB.reset_counts()
gmcpfor(6); mapper.onroom(); STUB.runtimers()
check(STUB.map.rooms[6].data.outdoors == nil and STUB.map.rooms[6].data.indoors == nil, "an earlier version's outdoors key goes")
check(STUB.c("clearRoomUserDataItem") == 1, "in one call, got " .. STUB.c("clearRoomUserDataItem"))
check(not said():find("Updated room", 1, true), "unreported, as the room is no different: " .. said())
mapper.settings:setOption("showmappingmessages", "off", true)

print("== a room first mapped from a neighbour's exit gets its zone when entered")
buildtown()
raiseEvent("sysMapDownloadEvent"); STUB.runtimers()
gmcpfor(3); gmcp.Room.Info.Exits.east = { room_id = 12 }
mapper.onroom(); STUB.runtimers()
local room12 = STUB.map.rooms[12]
check(room12 ~= nil and room12.data.Area == "Town" and room12.data.Zone == nil,
    "room 12 is made from room 3's exit, with an area and no zone")
gmcpfor(12, { name = "Lane end" }); gmcp.Room.Info.Exits = { west = { room_id = 3 } }
mapper.onroom(); STUB.runtimers()
check(room12 ~= nil and room12.data.Zone == "Town zone" and room12.data.Area == "Town",
    "standing in it records its zone, got " .. tostring(room12 and room12.data.Zone))
local infoline = STUB.mapinfo and STUB.mapinfo() or ""
check(infoline:find("Zone: Town zone", 1, true) ~= nil, "the line over the map shows the zone, got '" .. infoline .. "'")
-- The same room entered again writes nothing to it
STUB.reset_counts()
gmcpfor(12, { name = "Lane end" }); gmcp.Room.Info.Exits = { west = { room_id = 3 } }
mapper.onroom(); STUB.runtimers()
check(STUB.c("setRoomUserData") == 0 and STUB.c("clearRoomUserDataItem") == 0,
    "a second arrival writes no room user data, got " .. STUB.c("setRoomUserData") .. "/" .. STUB.c("clearRoomUserDataItem"))
check(STUB.c("getAllRoomUserData") == 1, "and reads it once, got " .. STUB.c("getAllRoomUserData"))
-- With autocreateareas off, a room made from an exit stays in the Default Area
-- and keeps the area the game names for it
local autocreatezone = mapper.settings.autocreateareas
mapper.settings:setOption("autocreateareas", false, true)
STUB.newmap()
raiseEvent("sysMapDownloadEvent"); STUB.runtimers()
gmcpfor(80, { name = "Gate", coordinates = "Town zone, 0, 0, 0" })
gmcp.Room.Info.Exits = { east = { room_id = 81 } }
mapper.onroom(); STUB.runtimers()
gmcpfor(81, { name = "Lane", coordinates = "Town zone, 1, 0, 0" })
gmcp.Room.Info.Exits = { west = { room_id = 80 } }
mapper.onroom(); STUB.runtimers()
local room81 = STUB.map.rooms[81]
check(room81 ~= nil and getRoomArea(81) == -1 and room81.data.Area == "Town" and room81.data.Zone == "Town zone",
    "a room made from an exit, in the Default Area, keeps its area and gets its zone")
mapper.settings:setOption("autocreateareas", autocreatezone, true)

print("== a room of an area the mapper knows costs no table of the areas")
buildtown()
raiseEvent("sysMapDownloadEvent"); STUB.runtimers()
STUB.reset_counts()
gmcpfor(5); mapper.onroom()
gmcpfor(10, { name = "New room", coordinates = "Town zone, 4, 1, 0" })
gmcp.Room.Info.Exits = { west = { room_id = 3 } }
mapper.onroom()
STUB.runtimers()
local tables = STUB.c("getAreaTable")
check(tables == 0, "no area table read, got " .. tables)
check(STUB.c("raise:mapper map reloaded") == 0, "and the map is not redone")
check(roomExists(10) and getRoomArea(10) == getAreaTable()["Town"], "the new room is filed in Town")

-- Mudlet hands a freed area ID to the next area made, and a lock is kept by ID,
-- so a lock that outlives its area would close whatever area is made next
local OPTIONS = "/home/mapper.options.lua"
local function savedwithoutlocks()
    local saved = STUB.files[OPTIONS]
    return saved ~= nil and next(saved.locked_areas or {}) == nil
end

print("== mapper reset forgets the locks of the areas it deletes")
local oldtown = getAreaTable()["Town"]
mapper.lockArea(oldtown, true, true)
check(mapper.arealocked(oldtown) and lockedinmap(oldtown), "Town is locked before the reset")
STUB.files[OPTIONS] = nil
STUB.clearout()
mapper.commands.reset(); mapper.commands.reset()
check(next(mapper.locked) == nil, "no area is left locked")
check(savedwithoutlocks(), "the settings file is saved without the lock")
check(said():find("Deleted the map and the lock on 1 area. It will be built again as you walk.", 1, true) ~= nil,
    "it says the lock went")
gmcpfor(60, { name = "Quay", area = "Harbour zone", area_name = "Harbour", coordinates = "Harbour zone, 0, 0, 0" })
mapper.onroom()
local harbour = getAreaTable()["Harbour"]
check(harbour == oldtown, "the first area made after the reset is given Town's ID, got " .. tostring(harbour))
check(roomExists(60) and getRoomArea(60) == harbour, "the room is filed in it")
check(not mapper.arealocked(harbour), "the area that took the ID is not locked")
check(roomExists(60) and not roomLocked(60), "nor is the room mapped into it")
check(not lockedinmap(harbour), "nor does the map record it as locked")
STUB.runtimers()

print("== mapper reset with no lock to forget says what it always said")
STUB.clearout()
mapper.commands.reset(); mapper.commands.reset()
check(said():find("Deleted the map. It will be built again as you walk.", 1, true) ~= nil, "the message is unchanged")
check(not said():find("lock on", 1, true), "and mentions no lock")

print("== a map deleted behind the mapper's back: an area it never knew does not take over a lock")
local lockedtown = buildtown()
raiseEvent("sysMapDownloadEvent"); STUB.runtimers()
mapper.lockArea(lockedtown, true, true)
-- No event: the next room is the first the mapper hears of it, and Wilds is a
-- name it has never looked up, so nothing tells it the map went
STUB.newmap()
STUB.files[OPTIONS] = nil
gmcpfor(61, { name = "Heath", area = "Wilds zone", area_name = "Wilds", coordinates = "Wilds zone, 5, 5, 0" })
mapper.onroom()
local wilds = getAreaTable()["Wilds"]
check(wilds == lockedtown, "Wilds is given Town's old ID, got " .. tostring(wilds))
check(roomExists(61) and getRoomArea(61) == wilds, "the room is filed in it")
check(not mapper.arealocked(wilds), "Wilds is not locked")
check(roomExists(61) and not roomLocked(61), "nor is the room mapped into it")
check(mapper.locked[lockedtown] == nil, "Town's lock is forgotten")
check(savedwithoutlocks(), "and the settings file is saved without it")
STUB.runtimers()

print("== a map deleted behind the mapper's back: Town made again is not locked either")
lockedtown = buildtown()
raiseEvent("sysMapDownloadEvent"); STUB.runtimers()
mapper.lockArea(lockedtown, true, true)
STUB.newmap()
gmcpfor(62, { name = "Square", coordinates = "Town zone, 2, 2, 0" })
mapper.onroom()
local newtown = getAreaTable()["Town"]
check(newtown == lockedtown, "Town is made again under its old ID, got " .. tostring(newtown))
check(roomExists(62) and getRoomArea(62) == newtown, "the room is filed in it")
check(not mapper.arealocked(newtown), "Town made again is not locked")
check(roomExists(62) and not roomLocked(62), "nor is the room mapped into it")
STUB.runtimers()

print("== a lock on an area still on the map is kept when another area is made")
lockedtown = buildtown()
raiseEvent("sysMapDownloadEvent"); STUB.runtimers()
mapper.lockArea(lockedtown, true, true)
STUB.files[OPTIONS] = nil
gmcpfor(63, { name = "Glade", area = "Grove zone", area_name = "Grove", coordinates = "Grove zone, 0, 0, 0" })
mapper.onroom()
local grove = getAreaTable()["Grove"]
check(grove ~= nil and grove ~= lockedtown, "Grove gets an ID of its own, got " .. tostring(grove))
check(mapper.arealocked(lockedtown) and lockedinmap(lockedtown), "Town stays locked")
check(not mapper.arealocked(grove) and roomExists(63) and not roomLocked(63), "Grove and its room are open")
check(STUB.files[OPTIONS] == nil, "with no lock forgotten, the settings file is not written")
gmcpfor(10, { name = "New room", coordinates = "Town zone, 4, 1, 0" })
gmcp.Room.Info.Exits = { west = { room_id = 3 } }
mapper.onroom()
check(roomExists(10) and getRoomArea(10) == lockedtown and roomLocked(10), "a new room mapped into Town is locked")
mapper.lockArea(lockedtown, false, true)
STUB.runtimers()

-- The drift's spectral roots and a mutator's exits come with details.temporary
-- and go again, so the map is left as it was without them, except that a stored
-- exit whose name a mutator's exit has taken, leading elsewhere, is locked for
-- walks while it lasts
local MUTATOR_EAST = { room_id = 777, delta_x = 1, delta_y = 0, delta_z = 0, details = { temporary = true } }
local function ownexits(eastdoor)
    gmcpfor(5)
    gmcp.Room.Info.Exits.east = { room_id = 6, details = { type = "door", name = "gate", state = eastdoor,
        passable = eastdoor ~= "locked" } }
end

print("== exits marked temporary are not stored")
local autoclear = mapper.settings.autoclear
mapper.settings:setOption("autoclear", true, true)
mapper.settings:setOption("showmappingmessages", "on", true)
buildtown()
raiseEvent("sysMapDownloadEvent"); STUB.runtimers()
-- One plain arrival first, so the room's own flags are settled and the next
-- one reports only what its exits do
gmcpfor(5); mapper.onroom(); STUB.runtimers()
local room5 = STUB.map.rooms[5]
STUB.clearout()
gmcpfor(5)
local exits = gmcp.Room.Info.Exits
exits.northwest = { room_id = 339, delta_x = -1, delta_y = 1, delta_z = 0, details = { temporary = true } }
exits["spectral roots"] = { room_id = 340, details = { temporary = true } }
exits.up = { room_id = 0, details = { temporary = true } }
exits.east = { room_id = 777, delta_x = 1, delta_y = 0, delta_z = 0,
    details = { temporary = true, type = "door", name = "gate", state = "locked", passable = false } }
STUB.reset_counts()
mapper.onroom(); STUB.runtimers()
check(not roomExists(339) and room5.exits.northwest == nil, "no room 339 and no northwest exit")
check(not roomExists(340) and room5.special["spectral roots"] == nil, "no room 340 and no spectral roots exit")
check(next(room5.stubs) == nil, "no stub, got " .. table.concat(getExitStubs1(5), ","))
check(room5.exits.east == 6 and not roomExists(777), "a mutator's east leaves the stored east to 6, got " .. tostring(room5.exits.east))
check(room5.doors.e == nil, "and puts no door on it")
check(hasExitLock(5, "east"), "but locks it for walks, as the mutator's east leads elsewhere")
for _, word in ipairs({ "Created", "Added", "Marked", "removed" }) do
    check(not said():find(word, 1, true), "nothing reported with '" .. word .. "': " .. said())
end
check(STUB.c("raise:mapper updated map") == 1, "the lock is reported as a change to the map once, got "
    .. STUB.c("raise:mapper updated map"))

print("== a mutator's exit over a door the room has leaves the door as it is and locks the exit")
ownexits("open"); mapper.onroom(); STUB.runtimers()
check(room5.doors.e == 1 and not hasExitLock(5, "east"), "the room's own open door is stored, unlocked")
STUB.clearout()
gmcpfor(5); gmcp.Room.Info.Exits.east = MUTATOR_EAST
mapper.onroom(); STUB.runtimers()
check(room5.exits.east == 6 and room5.doors.e == 1 and hasExitLock(5, "east"),
    "the mutator's east keeps the exit to 6 and door 1, and locks the exit")
check(mapper.getPath(5, 6) and speedWalkDir[1] ~= "east" and #speedWalkPath == 3,
    "a walk from 5 to 6 goes round, got " .. table.concat(speedWalkDir or {}, ","))
-- The mutator ends, and the server sends the room's own exits again
ownexits("open"); mapper.onroom(); STUB.runtimers()
check(room5.exits.east == 6 and room5.doors.e == 1 and not hasExitLock(5, "east"),
    "the room's own east is as it was, unlocked again")
check(not said():find("removed", 1, true), "nothing reported removed: " .. said())
-- A door this player cannot open keeps its lock while a mutator's exit has its name
ownexits("locked"); mapper.onroom(); STUB.runtimers()
check(room5.doors.e == 3 and hasExitLock(5, "east"), "the room's own locked door is stored, locked")
gmcpfor(5); gmcp.Room.Info.Exits.east = MUTATOR_EAST
mapper.onroom(); STUB.runtimers()
check(room5.exits.east == 6 and room5.doors.e == 3 and hasExitLock(5, "east"),
    "the mutator's east keeps the locked door and its lock")

print("== a mutator's exit leading where the room's own does leaves it open")
gmcpfor(5); mapper.onroom(); STUB.runtimers()
check(room5.exits.east == 6 and room5.doors.e == nil and not hasExitLock(5, "east"), "the room's own east, no door or lock")
gmcpfor(5); gmcp.Room.Info.Exits.east = { room_id = 6, details = { temporary = true } }
STUB.reset_counts()
mapper.onroom(); STUB.runtimers()
check(room5.exits.east == 6 and not hasExitLock(5, "east"), "the exit to 6 stays unlocked")
check(STUB.c("raise:mapper updated map") == 0, "and the map is not reported changed, got " .. STUB.c("raise:mapper updated map"))

print("== a temporary exit over a special exit the room has locks it")
gmcpfor(5); gmcp.Room.Info.Exits["enter portal"] = { room_id = 7 }
mapper.onroom(); STUB.runtimers()
check(room5.special["enter portal"] == 7 and not hasSpecialExitLock(5, 7, "enter portal"), "the portal to 7 is stored, unlocked")
gmcpfor(5); gmcp.Room.Info.Exits["enter portal"] = { room_id = 340, details = { temporary = true } }
mapper.onroom(); STUB.runtimers()
check(hasSpecialExitLock(5, 7, "enter portal"), "the portal to 7 is locked while a temporary exit has its name")
local to340 = false
for _, to in pairs(room5.special) do if to == 340 then to340 = true end end
check(room5.special["enter portal"] == 7 and not to340 and not roomExists(340), "no special exit to 340 and no room 340")
gmcpfor(5); gmcp.Room.Info.Exits["enter portal"] = { room_id = 7 }
mapper.onroom(); STUB.runtimers()
check(room5.special["enter portal"] == 7 and not hasSpecialExitLock(5, 7, "enter portal"), "the room's own portal is open again")

-- A copy of the drift's room made for one player per death, as the server
-- sends it: its own id, and the id of the room it was copied from
local DRIFT = { instance_of = 2, name = "Caedhriel's Embrace", area = "The Aetherdrift", area_name = "The Aetherdrift",
    coordinates = "The Aetherdrift, 0, 0, 0", details = { "ephemeral" }, environment = "aether" }
local function driftcopy(id)
    gmcpfor(id, DRIFT)
    gmcp.Room.Info.Exits = { ["spectral roots"] = { room_id = 3, details = { temporary = true } } }
end
local COPIES = { 1000000001, 1000000002 }
local function leadstocopy()
    for _, r in pairs(STUB.map.rooms) do
        for _, to in pairs(r.exits) do if to == COPIES[1] or to == COPIES[2] then return true end end
        for _, to in pairs(r.special) do if to == COPIES[1] or to == COPIES[2] then return true end end
    end
    return false
end

print("== a copy of a room is mapped as the room it was copied from, and earlier copies go")
buildtown()
local drift = addAreaName("The Aetherdrift")
-- Two copies an earlier version mapped under their own ids, stacked on the
-- cell of the room they were made from, with ways into them from rooms that
-- stay, and a room of the same area on the next cell
for _, id in ipairs(COPIES) do
    addRoom(id); setRoomArea(id, drift); setRoomCoordinates(id, 0, 0, 0); setRoomName(id, "Caedhriel's Embrace")
end
setExit(COPIES[1], COPIES[2], "in")
addSpecialExit(1, COPIES[1], "pray")
setExit(9, COPIES[2], "up"); setDoor(9, "up", 1)
addRoom(950); setRoomArea(950, drift); setRoomCoordinates(950, 1, 0, 0); setRoomName(950, "Drift edge")
raiseEvent("sysMapDownloadEvent"); STUB.runtimers()
STUB.clearout(); STUB.reset_counts()
driftcopy(1000000005); mapper.onroom(); STUB.runtimers()
local x2, y2, z2 = getRoomCoordinates(2)
check(roomExists(2) and getRoomArea(2) == drift and x2 == 0 and y2 == 0 and z2 == 0
    and getRoomName(2) == "Caedhriel's Embrace", "room 2 is the drift's room, at 0,0,0 in its area")
check(not roomExists(1000000005), "no room is made for the copy's own id")
check(not roomExists(COPIES[1]) and not roomExists(COPIES[2]), "the earlier copies are gone")
check(not leadstocopy() and STUB.map.rooms[9].doors.up == nil, "nothing leads to them, and room 9's door into one went with its exit")
local x950, y950, z950 = getRoomCoordinates(950)
check(roomExists(950) and getRoomArea(950) == drift and x950 == 1 and y950 == 0 and z950 == 0
    and getRoomName(950) == "Drift edge", "the room on the next cell is untouched")
check(mapper.currentroom == 2, "the player is in room 2, got " .. tostring(mapper.currentroom))
check(next(STUB.map.rooms[2].special) == nil, "the spectral roots are not stored on room 2")
check(said():find("Removed 2 earlier copies of this room.", 1, true) ~= nil, "the removal is reported: " .. said())
check(STUB.c("raise:mapper updated map") >= 1, "the map is reported changed")
-- The next death, in another copy
STUB.clearout(); STUB.reset_counts()
driftcopy(1000000006); mapper.onroom(); STUB.runtimers()
check(STUB.c("addRoom") == 0 and STUB.c("deleteRoom") == 0, "no room made or removed, got "
    .. STUB.c("addRoom") .. "/" .. STUB.c("deleteRoom"))
check(STUB.c("getRoomsByPosition") == 1, "one cell read, got " .. STUB.c("getRoomsByPosition"))
check(STUB.c("setRoomUserData") == 0 and STUB.c("clearRoomUserDataItem") == 0,
    "a copy comes with room 2's own zone and area, so nothing is written to it, got "
    .. STUB.c("setRoomUserData") .. "/" .. STUB.c("clearRoomUserDataItem"))
check(STUB.map.rooms[2].data.Zone == "The Aetherdrift" and STUB.map.rooms[2].data.Area == "The Aetherdrift",
    "room 2 keeps the drift's zone and area")
local cell = getRoomsByPosition1(drift, 0, 0, 0)
check(#cell == 1 and cell[1] == 2, "room 2 is the only room on its cell")
check(not roomExists(1000000006) and mapper.currentroom == 2, "the second copy is room 2 as well")
check(not said():find("Removed", 1, true), "nothing reported removed: " .. said())
-- One copy left behind by an earlier version is named
addRoom(1000000003); setRoomArea(1000000003, drift); setRoomCoordinates(1000000003, 0, 0, 0)
STUB.clearout()
driftcopy(1000000008); mapper.onroom(); STUB.runtimers()
check(not roomExists(1000000003) and said():find("Removed room 1000000003, an earlier copy of this one.", 1, true) ~= nil,
    "a single copy is removed and named: " .. said())
-- An arrival in a room that is no copy reads no cell
STUB.reset_counts()
gmcpfor(5); mapper.onroom(); STUB.runtimers()
check(STUB.c("getRoomsByPosition") == 0, "a room that is no copy reads no cell, got " .. STUB.c("getRoomsByPosition"))

print("== a copy mapped into the Default Area removes nothing")
-- With autocreateareas off, the rooms of every map go in the Default Area,
-- where cells of different maps overlap
local autocreatedrift = mapper.settings.autocreateareas
mapper.settings:setOption("autocreateareas", false, true)
STUB.newmap()
raiseEvent("sysMapDownloadEvent"); STUB.runtimers()
addRoom(70); setRoomCoordinates(70, 0, 0, 0); setRoomName(70, "Village square")
driftcopy(1000000007); mapper.onroom(); STUB.runtimers()
check(roomExists(2) and getRoomArea(2) == -1, "room 2 is mapped, in the Default Area")
check(roomExists(70), "a room of another map on the same cell stays")
mapper.settings:setOption("autocreateareas", autocreatedrift, true)
mapper.settings:setOption("showmappingmessages", "off", true)
mapper.settings:setOption("autoclear", autoclear, true)

print("== a map that arrives shows the player in the room they are standing in")
-- Mudlet keeps the player's room per profile name, so a map saved under
-- another profile's name arrives without one for this player
buildtown()
gmcpfor(5)
mapper.currentroom = nil; STUB.centered = nil
raiseEvent("sysMapDownloadEvent"); STUB.runtimers()
check(STUB.centered == 5 and mapper.currentroom == 5, "the player is put in room 5, got "
    .. tostring(STUB.centered) .. "/" .. tostring(mapper.currentroom))
check(mapper.currentroomname == getRoomName(5), "under the room's name, got " .. tostring(mapper.currentroomname))
-- A copy of a room is shown as the room it was copied from
mapper.currentroom = nil; STUB.centered = nil
gmcpfor(1000000009, { instance_of = 5 })
raiseEvent("sysMapDownloadEvent"); STUB.runtimers()
check(STUB.centered == 5 and mapper.currentroom == 5, "a copy of room 5 puts the player in room 5, got "
    .. tostring(STUB.centered) .. "/" .. tostring(mapper.currentroom))
-- A map without the player's room is left as it came
STUB.newmap()
gmcpfor(5)
mapper.currentroom = nil; STUB.centered = nil
raiseEvent("sysMapDownloadEvent"); STUB.runtimers()
check(STUB.centered == nil and mapper.currentroom == nil, "a map without the room puts the player nowhere, got "
    .. tostring(STUB.centered) .. "/" .. tostring(mapper.currentroom))

print("== an install of the package puts the player back in their room")
-- An update installs in the middle of a session, on the map already loaded,
-- half a second after Mudlet reports the install
buildtown()
gmcpfor(5)
mapper.currentroom = nil; STUB.centered = nil
raiseEvent("sysInstallPackage", "WillowdaleMudletMapper")
check(STUB.centered == nil, "nothing is centred before the package has settled")
STUB.runtimers(0.5)
check(STUB.centered == 5 and mapper.currentroom == 5, "the player is put in room 5, got "
    .. tostring(STUB.centered) .. "/" .. tostring(mapper.currentroom))
-- Another package's install is none of the mapper's business
mapper.currentroom = nil; STUB.centered = nil
raiseEvent("sysInstallPackage", "some-other-package"); STUB.runtimers(0.5)
check(STUB.centered == nil and mapper.currentroom == nil, "another package's install centres on nothing")

---------------------------------------------------------------------------
-- The updater, from version 1.9.2, against feeds the tests write. Nothing is
-- downloaded or installed: the stand-in records what was asked for, and a test
-- finishes a download by writing the file, as Mudlet would.
local FEEDFILE = "/home/map downloads/releases.json"
local PACKAGEFILE = "/home/map downloads/WillowdaleMudletMapper.mpackage"
local ATTEMPTFILE = "/home/map downloads/mapper_update_attempt.txt"

-- Nothing downloaded, installed or on record, nothing under way, nothing said
local function freshupdater()
    STUB.disk, STUB.downloads, STUB.installed, STUB.uninstalled, STUB.reloaded = {}, {}, {}, {}, {}
    mapper.version = "1.9.2"
    mapper.silentupdate, mapper.checkingupdates, mapper.newmapperversion, mapper.isUpdating = nil, nil, nil, nil
    STUB.clearout()
end

local function release(version, action)
    return { version = version, released = "2026-12-02", action = action, changes = { "Changed things in " .. version } }
end

-- A check whose feed arrives with these releases, newest first
local function checkwith(releases, verbose)
    if verbose then
        mapper.checkupdateverbose()
    else
        mapper.updateCheckVerbose = false
        mapper.checkforupdate()
    end
    STUB.finishdownload(FEEDFILE, yajl.to_string(releases))
end

local function packagedownloads()
    local n = 0
    for _, download in ipairs(STUB.downloads) do
        if download.path == PACKAGEFILE then n = n + 1 end
    end
    return n
end

-- What the mapper said, without the named colours an update notice carries
local function plain()
    return (said():gsub("<[%a_]+>", ""))
end

print("== an update that needs nothing installs on its own, saying nothing")
freshupdater()
mapper.checkupdatestart()
STUB.runtimers(10)
check(#STUB.downloads == 1 and STUB.downloads[1].path == FEEDFILE, "the login check fetches the feed")
STUB.finishdownload(FEEDFILE, yajl.to_string({ release("1.9.3"), release("1.9.2") }))
check(packagedownloads() == 1, "the package is downloaded, got " .. packagedownloads())
check(STUB.disk[ATTEMPTFILE] == "1.9.3\n", "the attempt is on record, got " .. tostring(STUB.disk[ATTEMPTFILE]))
check(mapper.newmapperversion == "1.9.3", "mapper update still knows the version")
STUB.finishdownload(PACKAGEFILE, "package")
check(STUB.uninstalled[1] == "WillowdaleMudletMapper" and #STUB.uninstalled == 1, "the old package is uninstalled")
STUB.runtimers(1)
check(STUB.installed[1] == PACKAGEFILE, "and the new one installed, got " .. tostring(STUB.installed[1]))
check(mapper.isUpdating == nil, "the uninstall was taken as an update")
check(not plain():find("%S"), "nothing is said on the way, got: " .. plain())

print("== after an update, one line names the old version and the new")
STUB.clearout()
mapper.version = "1.9.2"
dofile(ROOT .. "core/load_settings.lua")
check(plain():find("Updated 1.9.2 %-> __VERSION__%.") ~= nil, "the versions are named, got: " .. plain())
check(select(2, plain():gsub("Updated", "")) == 1 and not plain():find("Script updated"), "once, and only that")
-- The install handler reloads the settings right after the scripts load
mapper.reload()
check(not plain():find("loaded%.") and not plain():find("Settings restored"),
	"the reload after an update adds no line of its own, got: " .. plain())
STUB.runtimers(3)
check(mapper.justupdated == nil, "and a later reload speaks again")
STUB.clearout()
mapper.reload()
check(plain():find("loaded%.") ~= nil, "as this one does, got: " .. plain())

print("== the newest release needs something from the player: asked, nothing downloaded")
freshupdater()
checkwith({ release("1.9.3", "Run `mapper regenerate` after updating."), release("1.9.2") })
check(packagedownloads() == 0, "no package downloaded")
check(STUB.disk[ATTEMPTFILE] == nil, "no attempt on record")
check(plain():find("Update available") ~= nil and plain():find("mapper update") ~= nil, "the update is offered: " .. plain())
check(STUB.text():find("<ForestGreen><u>Click here to install the update</u><reset><reset>  or type <yellow>mapper update", 1, true) ~= nil,
    "the link and typed command match the Willowdale UI's offer: green underlined words, yellow command")
check(plain():find("needs something from you") ~= nil, "it says the update needs something")
check(plain():find("Action needed: Run `mapper regenerate` after updating%.") ~= nil, "and shows what")
check(STUB.text():find("<orange_red>regenerate") ~= nil, "in its own colour, every word of it")
-- Asked for, it installs as it always has
STUB.clearout()
mapper.commands.update()
check(packagedownloads() == 1 and plain():find("Downloading mapper update") ~= nil, "mapper update downloads it")
STUB.finishdownload(PACKAGEFILE, "package")
check(#STUB.uninstalled == 1, "and installs it when it arrives")

print("== a skipped release in between needs something: asked")
freshupdater()
checkwith({ release("1.9.4"), release("1.9.3", "Log out and back in after updating."), release("1.9.2") })
check(packagedownloads() == 0, "no package downloaded")
check(plain():find("Action needed: Log out and back in") ~= nil, "the skipped release's action is shown")
check(plain():find("1%.9%.4") ~= nil and plain():find("1%.9%.3") ~= nil, "under the notes of both releases")

print("== an action on the installed version or older is not asked about again")
freshupdater()
checkwith({ release("1.9.3"), release("1.9.2", "Something from long ago."), release("1.9.1", "And older.") })
check(packagedownloads() == 1 and not plain():find("Update available"), "installed on its own")

print("== autoupdate off: asked")
freshupdater()
mapper.settings:setOption("autoupdate", "off", true)
checkwith({ release("1.9.3"), release("1.9.2") })
check(packagedownloads() == 0 and plain():find("Update available") ~= nil, "offered, not downloaded")
check(not plain():find("needs something"), "with no word of an action")
mapper.settings:setOption("autoupdate", "on", true)

print("== a dev profile: asked")
freshupdater()
_willowdale_mapper_devmode = true
checkwith({ release("1.9.3"), release("1.9.2") })
check(packagedownloads() == 0 and plain():find("Update available") ~= nil, "devmode: offered, not downloaded")
_willowdale_mapper_devmode = nil
freshupdater()
Muddler = {}
checkwith({ release("1.9.3"), release("1.9.2") })
check(packagedownloads() == 0 and plain():find("Update available") ~= nil, "Muddler: offered, not downloaded")
Muddler = nil

print("== a silent attempt that did not take: asked, not downloaded again")
freshupdater()
checkwith({ release("1.9.3"), release("1.9.2") })
check(packagedownloads() == 1, "the first check downloads")
STUB.clearout()
STUB.faildownload(PACKAGEFILE)
check(not plain():find("%S"), "a failed silent download says nothing, got: " .. plain())
check(mapper.silentupdate == nil, "and leaves nothing under way")
checkwith({ release("1.9.3"), release("1.9.2") })
check(packagedownloads() == 1, "the next check does not download again, got " .. packagedownloads())
check(plain():find("The automatic update to 1.9.3 did not complete%.") ~= nil, "it says the update did not complete")
check(plain():find("Update available") ~= nil, "and offers it")
-- A newer version than the one that failed is tried
STUB.clearout()
checkwith({ release("1.9.4"), release("1.9.3"), release("1.9.2") })
check(packagedownloads() == 2 and STUB.disk[ATTEMPTFILE] == "1.9.4\n", "a newer version is tried silently")
check(not plain():find("Update available"), "without asking")
-- A failed download is reported when the player asked for the check
freshupdater()
checkwith({ release("1.9.3"), release("1.9.2") }, true)
STUB.faildownload(PACKAGEFILE, "Connection refused")
check(plain():find("Failed to download the update: Connection refused") ~= nil, "mapper check reports a failed download")

print("== the package arrives during a walk: held until the walk ends")
buildtown()
raiseEvent("sysMapDownloadEvent"); STUB.runtimers()
gmcpfor(1); mapper.onroom(); STUB.runtimers()
freshupdater()
local feed = yajl.to_string({ release("1.9.3"), release("1.9.2") })
mapper.checkforupdate(); STUB.finishdownload(FEEDFILE, feed)
mapper.gotoRoom(9); STUB.runtimers()
check(mapper.autowalking, "the walk is under way")
STUB.finishdownload(PACKAGEFILE, "package")
STUB.runtimers()
check(#STUB.uninstalled == 0, "nothing installed during the walk")
check(mapper.silentupdate and mapper.silentupdate.held, "the install is held")
-- Checking again while it waits is not a failed attempt
STUB.clearout()
mapper.checkupdateverbose(); STUB.finishdownload(FEEDFILE, feed)
check(packagedownloads() == 1 and not plain():find("did not complete"), "a check meanwhile downloads nothing more")
check(plain():find("installs when the walk ends") ~= nil, "and says it is waiting: " .. plain())
gmcpfor(9); mapper.onroom()
check(not mapper.autowalking and #STUB.uninstalled == 0, "arrived; the install is not made inside the arrival")
STUB.runtimers()
check(#STUB.uninstalled == 1, "but straight after it")
STUB.runtimers(1)
check(STUB.installed[1] == PACKAGEFILE, "the new package installed")
check(mapper.silentupdate == nil, "nothing left waiting")
-- A walk stopped by hand ends it as well
freshupdater()
gmcpfor(1); mapper.onroom(); STUB.runtimers()
checkwith({ release("1.9.3"), release("1.9.2") })
mapper.gotoRoom(9); STUB.runtimers()
STUB.finishdownload(PACKAGEFILE, "package")
check(#STUB.uninstalled == 0, "held during the second walk")
mapper.stop(); STUB.runtimers()
check(#STUB.uninstalled == 1, "installed once the walk is stopped")
-- An update the player asks for during a walk installs at once
freshupdater()
gmcpfor(1); mapper.onroom(); STUB.runtimers()
checkwith({ release("1.9.3"), release("1.9.2") })
mapper.gotoRoom(9); STUB.runtimers()
STUB.finishdownload(PACKAGEFILE, "package")
mapper.commands.update()
STUB.finishdownload(PACKAGEFILE, "package")
check(mapper.autowalking and #STUB.uninstalled == 1, "mapper update installs mid-walk, taking over the held one")
mapper.stop(); STUB.runtimers()
check(#STUB.uninstalled == 1, "which does not install a second time when the walk ends")

print("== a feed no newer than the installed version: nothing happens")
freshupdater()
checkwith({ release("1.9.2"), release("1.9.1") })
check(packagedownloads() == 0 and not plain():find("%S"), "nothing downloaded, nothing said: " .. plain())
check(mapper.newmapperversion == nil, "no version for mapper update")
checkwith({ release("1.9.1") }, true)
check(plain():find("You're running the latest version %(1.9.2%)") ~= nil, "mapper check says so")

print("== a feed that cannot be fetched does not block the next check")
freshupdater()
mapper.checkforupdate()
check(mapper.checkingupdates == true, "a check is under way")
STUB.faildownload(FEEDFILE)
check(mapper.checkingupdates == false, "the error ends it")
check(not plain():find("%S"), "silently, from the login check")
mapper.checkupdateverbose()
check(#STUB.downloads == 2, "the next check goes out")
STUB.faildownload(FEEDFILE)
check(plain():find("Could not check for updates") ~= nil, "mapper check says it failed")

print("== the feed: an Action needed line becomes its release's action, and Unreleased stays out")
local sample = os.tmpname()
local samplefile = assert(io.open(sample, "w"))
samplefile:write(table.concat({
    "# Changelog", "",
    "Action needed: a line above every release belongs to none.", "",
    "## Unreleased", "",
    "Action needed: Not released yet.", "",
    "- Changed something not released yet", "",
    "## 1.2.0 - 2026-01-02", "",
    "Action needed: Run `mapper regenerate` after updating,",
    "or old \"areas\" keep their old names.", "",
    "- Changed how areas are named,",
    "  over two lines", "",
    "## 1.1.0 - 2026-01-01", "",
    "- Fixed a thing", "",
}, "\n"))
samplefile:close()
local generator = io.popen(string.format("%s %q %q", arg[-1] or "lua5.1", HERE .. "/../changelog_to_releases.lua", sample))
local feedtext = generator:read("*a")
generator:close()
os.remove(sample)
local generated = yajl.to_value(feedtext) or {}
check(#generated == 2 and generated[1].version == "1.2.0", "two releases, newest first, got " .. #generated)
check(generated[1] and generated[1].action == 'Run mapper regenerate after updating, or old "areas" keep their old names.',
    "the wrapped line is the action, got " .. tostring(generated[1] and generated[1].action))
check(generated[1] and #generated[1].changes == 1 and generated[1].changes[1] == "Changed how areas are named, over two lines",
    "and is not one of the changes")
check(generated[2] and generated[2].action == nil, "a release without the line has no action field")
check(feedtext:find('"released": "2026%-01%-02",\n        "action": ') ~= nil, "the field comes after released")
check(select(2, feedtext:gsub('"action"', "")) == 1, "only one action in the feed")
check(not feedtext:find("Not released") and not feedtext:find("belongs to none"), "nothing from Unreleased or the header")

print("== an uninstall clears the version, an update keeps it")
do
    local version = mapper.version
    mapper.isUpdating = true
    raiseEvent("sysUninstallPackage", "WillowdaleMudletMapper")
    check(mapper.version == version, "an update keeps the version for its Updated line")
    mapper.isUpdating = nil
    raiseEvent("sysUninstallPackage", "WillowdaleMudletMapper")
    check(mapper.version == nil, "a real uninstall clears the version other packages show, got " .. tostring(mapper.version))
    mapper.version = version

    -- A profile with Muddler installed skips the generic_mapper restore, and
    -- still has to clear the version.
    local muddler = Muddler
    Muddler = {}
    raiseEvent("sysUninstallPackage", "WillowdaleMudletMapper")
    check(mapper.version == nil, "a development profile clears the version too, got " .. tostring(mapper.version))
    mapper.version = version
    mapper.isUpdating = true
    raiseEvent("sysUninstallPackage", "WillowdaleMudletMapper")
    check(mapper.version == version, "an update in a development profile keeps the version")
    mapper.isUpdating = nil
    Muddler = muddler
end

print(string.format("\n%d passed, %d failed", passes, failures))
os.exit(failures == 0 and 0 or 1)
