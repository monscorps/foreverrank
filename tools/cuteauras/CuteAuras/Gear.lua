-- SPDX-License-Identifier: GPL-3.0-or-later
-- Biome gear (the owner, 2026-11-23): Forever's biomes give some pieces more where you stand ("doubled in Snowy areas",
-- "in Forest and Grassland areas"). Cute Auras keeps track of your biome pieces, equipped and in your bags, their
-- cooldowns, and whether swapping makes sense here, like a trinket manager for every slot:
--   in       a piece in your bags that works here, for a slot whose piece does not: swap it in
--   back     you left the biome: the piece you wore before it, back on
--   ready    your biome piece here is on cooldown, another for here is ready in your bags: swap to it
-- We don't know which sets people want, so each piece has its own "Show it in: World, PvP, 5-man, Raid" and Never (the
-- bar's Never, one key a piece, "gear:<id>"), on the icon's right-click and in the window's Biome gear tab. Swapping is
-- out of a fight only (the game's rule for armor and trinkets); "Swap for me" does it without a click, and leaves alone
-- a slot you changed by hand until the biomes where you stand change. Of the weapons it swaps a one-hander for a
-- one-hander in the main hand alone; the rest of both hands, and the ranged slot, it leaves to a click (byClick).
-- Where you stand: the client's area groups (D.BIOMES), matched by name to the zone texts in your language
-- (C_Map.GetAreaInfo): a zone by the zone's text, a subzone by the subzone's text inside its own zone only; Water while
-- you swim; and learned: a biome-gated aura of a worn piece, once the place has stayed the same a few seconds, proves
-- the biome there (kept by zone and subzone; in a place the data doesn't name, a subzone with no word of its own on a
-- biome keeps its zone's while that biome's aura is on you, until a read of your auras there says otherwise). Volcanic
-- has no area group in the client: it can't be told, so its pieces are never offered and never swapped off. A piece's
-- biomes: D.BIOME_ITEMS, else its own Equip and Use lines against the biome spells' own texts
-- (C_Spell.GetSpellDescription), else the English words; a set bonus or flavour text never counts.
local _, A = ...
local G = A.Part("Gear", { here = {}, pieces = {}, suggestions = {} })
local B, S, L, D = A.Bar, A.Spells, A.Look, A.Data
local C = L.C
local plain, call = A.Plain, A.Call

G.CONTEXTS = { { "solo", "World" }, { "pvp", "PvP" }, { "dungeon", "5-man" }, { "raid", "Raid" } }
local BIOME = {}
for _, b in ipairs(D.BIOMES) do BIOME[b.key] = b end
G.BIOME = BIOME
-- the biomes the client can't place (no area group, not Water): today Volcanic
local UNTOLD = {}
for _, b in ipairs(D.BIOMES) do if not b.areas and b.key ~= "water" then UNTOLD[b.key] = true end end
G.UNTOLD = UNTOLD
-- each biome's colour, for its name in the Biome gear tab and in tooltips (the bar keeps the gear part's pink: a bar's
-- colour there means its part). Spread so no two read alike: earth tones apart by lightness and warmth, Mountainous a
-- cool grey stone, Underground a dark umber, Wasteland a dry olive
G.COLOR = {
  forest = { 0.36, 0.80, 0.40 }, swamp = { 0.42, 0.56, 0.30 }, wasteland = { 0.70, 0.70, 0.30 }, desert = { 0.96, 0.76, 0.42 },
  volcanic = { 1.00, 0.42, 0.26 }, underground = { 0.62, 0.44, 0.30 }, mountainous = { 0.66, 0.70, 0.78 }, snowy = { 0.74, 0.92, 1.00 },
  water = { 0.30, 0.56, 1.00 }, haunted = { 0.72, 0.56, 0.98 },
}
-- a biome's name in its colour, for a line of text
function G.Colored(key)
  local b, c = BIOME[key], G.COLOR[key] or C.INK
  return string.format("|cff%02x%02x%02x%s|r", c[1] * 255, c[2] * 255, c[3] * 255, b and b.name or key)
end
function G.ColoredList(keys)
  local out = {}
  for _, k in ipairs(keys or {}) do out[#out + 1] = G.Colored(k) end
  return table.concat(out, ", ")
end

-- the slots a kind of item goes in (C_Item.GetItemInfoInstant's equipLoc)
local SLOTS = {
  INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_BODY = { 4 }, INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 },
  INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 },
  INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 }, INVTYPE_WEAPON = { 16, 17 },
  INVTYPE_2HWEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_SHIELD = { 17 },
  INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_THROWN = { 18 }, INVTYPE_RELIC = { 18 },
}
G.SLOTS = SLOTS
local SLOT_NAME = { [1] = "head", [2] = "neck", [3] = "shoulders", [5] = "chest", [6] = "waist", [7] = "legs", [8] = "feet",
  [9] = "wrists", [10] = "hands", [11] = "ring", [12] = "ring", [13] = "trinket", [14] = "trinket", [15] = "back",
  [16] = "main hand", [17] = "off hand", [18] = "ranged" }
G.SLOT_NAME = SLOT_NAME

function G.Settings()
  local s = A.Settings()
  if type(s.gear) ~= "table" then s.gear = {} end
  local g = s.gear
  if g.on == nil then g.on = true end
  if type(g.show) ~= "table" then g.show = { solo = true, pvp = true, dungeon = true, raid = true } end
  if type(g.items) ~= "table" then g.items = {} end
  -- (Swap for me is each character's now, A.Char().gearAuto: the old account-wide switch is let go, so no alt
  -- equips on another character's word)
  g.auto = nil
  -- (a piece's Never was once its own flag here, and a "back" icon's its own key: both move to the bar's one key a
  -- piece, "gear:<id>", once, so the icon's right-click and the tab agree)
  -- (the keys to move are listed first and moved after: a key added to a table while pairs walks it can end the walk
  -- with "invalid key to 'next'"; the flag is set once the move is done, so a move cut short runs again)
  if not g.neverOne then
    local never = s.never
    for id, it in pairs(g.items) do
      if type(it) == "table" and it.never then it.never = nil; never["gear:" .. id] = never["gear:" .. id] or tostring(id) end
    end
    local moving = {}
    for key, name in pairs(never) do
      local id = type(key) == "string" and key:match("^gear:back:(%d+)$")
      if id then moving[#moving + 1] = { key, id, name } end
    end
    for _, m in ipairs(moving) do
      never[m[1]] = nil
      never["gear:" .. m[2]] = never["gear:" .. m[2]] or m[3]
    end
    g.neverOne = true
  end
  return g
end
local function homeDB()
  local c = A.Char()
  if type(c.gearHome) ~= "table" then c.gearHome = {} end
  return c.gearHome
end
local function learnedDB()
  local a = A.Acct()
  if type(a.biomePlaces) ~= "table" then a.biomePlaces = {} end
  -- (places were kept by a bare name before, saved the moment the zone text changed and often with the last zone's
  -- aura still on: those are let go once; places are kept by "zone|subzone" now)
  if not a.biomePlacesKeyed then
    a.biomePlacesKeyed = true
    for k in pairs(a.biomePlaces) do if type(k) ~= "string" or not k:find("|", 1, true) then a.biomePlaces[k] = nil end end
  end
  return a.biomePlaces
end
-- how many places are learned, and forget them all (the Biome gear tab's button)
function G.LearnedCount()
  local n = 0
  for _ in pairs(learnedDB()) do n = n + 1 end
  return n
end
function G.ForgetPlaces()
  local db = learnedDB()
  for k in pairs(db) do db[k] = nil end
  B.Dirty("gear")
end

-- the content you are in: raid, dungeon (a 5-man), pvp (a battleground or arena), else solo (the open world)
function G.Context()
  if type(IsInInstance) == "function" then
    local ok, inside, kind = pcall(IsInInstance)
    kind = ok and plain(inside) == true and plain(kind) or nil
    if kind == "raid" then return "raid" elseif kind == "party" then return "dungeon" elseif kind == "pvp" or kind == "arena" then return "pvp" end
  end
  return "solo"
end
-- a piece's Never: the bar's own list, one key a piece (its "in", "ready" and "back" icons alike)
function G.Never(id) return B.Never("gear:" .. id) end
-- (false when the bar's Nevers are full: nothing was set)
function G.SetNever(id, on)
  local ok = B.SetNever("gear:" .. id, L.ItemName(id, "Item " .. id), on and true or false)
  B.Dirty("gear")
  return ok
end
-- whether a piece's suggestions show in a content: never with Never, else its own choice, else the defaults
function G.ShowsIn(id, ctxKey)
  if G.Never(id) then return false end
  local g = G.Settings()
  local it = g.items[id]
  if type(it) == "table" and type(it.show) == "table" and it.show[ctxKey] ~= nil then return it.show[ctxKey] end
  return g.show[ctxKey] ~= false
end
function G.SetShow(id, ctxKey, on)
  local g = G.Settings()
  local it = type(g.items[id]) == "table" and g.items[id] or {}
  it.show = type(it.show) == "table" and it.show or {}
  it.show[ctxKey] = on and true or false
  g.items[id] = it
  B.Dirty("gear")
end

----------------------------------------------------------------------------
-- where you stand
----------------------------------------------------------------------------
local function text(fn)
  local n = type(fn) == "function" and plain(call(fn)) or nil
  return type(n) == "string" and n ~= "" and n or nil
end
-- the areas' names in your language, made at login: [biome] = { [zone name] = true } for zones (and instances), and
-- [biome] = { [subzone name] = { [its zone's name] = true } } for subzones, which count inside their own zone only
local areaTop, areaSub
local function names()
  if areaTop then return areaTop, areaSub end
  local get = C_Map and C_Map.GetAreaInfo
  local function nameOf(id)
    local n = type(get) == "function" and plain(call(get, id)) or nil
    return type(n) == "string" and n ~= "" and n or nil
  end
  areaTop, areaSub = {}, {}
  for _, b in ipairs(D.BIOMES) do
    local top, sub = {}, {}
    for _, id in ipairs(b.areas or {}) do
      local n, z = nameOf(id), b.zones and b.zones[id]
      if n and not z then top[n] = true
      elseif n then
        local zn = nameOf(z)
        if zn then sub[n] = sub[n] or {}; sub[n][zn] = true end
      end
    end
    areaTop[b.key], areaSub[b.key] = top, sub
  end
  return areaTop, areaSub
end
-- the place, for what is learned: "zone|subzone" (the subzone empty in the open zone), nil while the client has none
local function placeKey()
  local zone = text(GetRealZoneText) or text(GetZoneText)
  if not zone then return nil end
  return zone .. "|" .. (text(GetSubZoneText) or "")
end
G.PlaceKey = placeKey
-- a biome-gated aura on you proves the biome where you stand, kept for that place. Only once the place has stayed the
-- same SETTLE seconds: at a border the zone text changes at once, while the server takes the last zone's aura off (or
-- puts the new one on) a moment later
local SETTLE = 3
-- (had: the biomes whose gated aura was on as you came in. gatedOn: those on at the last read of your auras. Both a
-- lasting aura's alone: a timed one, a Use's buff, proves its biome where it is on, but one that runs out after a
-- border never says "not here")
local settled = { key = nil, at = 0, had = {} }
local gatedOn, gatedNow, lastNow, given = {}, {}, {}, {}
-- the biomes a place carries from its zone: learned in another of its zone's subzones (true), where this one has no word
-- of its own (true, or false: a read here said otherwise), and only while its gated aura is on you, as you came in or at
-- the last read: what the border vouches for until a read here says (one carried on no aura at all was never judged:
-- a piece put on where it does nothing, a cave's underground in every subzone of its zone)
G.carried = {}
local function carriedOf(k, into)
  local db = learnedDB()
  local own = type(db[k]) == "table" and db[k] or nil
  local bar = k:find("|", 1, true)
  local z = bar and k:sub(1, bar) or (k .. "|")
  for key, set in pairs(db) do
    if key ~= k and type(key) == "string" and type(set) == "table" and key:sub(1, #z) == z then
      for b, v in pairs(set) do
        if v == true and not (own and own[b] ~= nil) and (settled.had[b] or gatedOn[b]) then into[b] = true end
      end
    end
  end
  return into
end
-- the biomes the data gives where you stand: into[biome] = the name it matched (the zone's, else the subzone's)
local function fromData(into)
  local top, sub = names()
  local zone, real = text(GetZoneText), text(GetRealZoneText)
  local subz, mini = text(GetSubZoneText), text(GetMinimapZoneText)
  local function inZone(zones) return zones and ((zone and zones[zone]) or (real and zones[real])) end
  for key, set in pairs(top) do
    local p = (zone and set[zone] and zone) or (real and set[real] and real) or nil
    local s = sub[key]
    if not p and subz and inZone(s[subz]) then p = subz end
    if not p and mini and inZone(s[mini]) then p = mini end
    if p then into[key] = p end
  end
  return into
end
function G.Here()
  local here = G.here
  for k in pairs(here) do here[k] = nil end
  fromData(here)
  local zone, real, subz = text(GetZoneText), text(GetRealZoneText), text(GetSubZoneText)
  local named = next(here) ~= nil
  local k = placeKey()
  local learned = k and learnedDB()[k]
  if type(learned) == "table" then
    for key, v in pairs(learned) do if v == true then here[key] = here[key] or subz or zone or real end end
  end
  -- (a place the data doesn't name: what its zone has learned, for a biome this subzone has no word on, while its aura
  -- is on you; so a subzone border never takes a piece off to put it back on once the new subzone has settled, A4c)
  local carry = G.carried
  for b in pairs(carry) do carry[b] = nil end
  if not named and k then
    carriedOf(k, carry)
    for key in pairs(carry) do here[key] = here[key] or subz or zone or real end
  end
  if A.Yes(IsSwimming) or A.Yes(IsSubmerged) then here.water = "water" end
  return here
end
-- the biomes here as one string (D.BIOMES' order): a slot changed by hand is left alone while it stays the same. The
-- land's alone: a swim or a dive changes no biome you stand in
local function hereSig(here)
  local s = ""
  for _, b in ipairs(D.BIOMES) do if here[b.key] and b.key ~= "water" then s = s .. b.key .. "," end end
  return s
end
local function moved(k)
  settled.key, settled.at = k, A.Now()
  local had = settled.had
  for b in pairs(had) do had[b] = nil end
  for b in pairs(gatedOn) do had[b] = true end
end
local function placeMoved()
  local k = placeKey()
  if k ~= settled.key then moved(k) end
  -- (a look again once it has settled: the gear part reads your auras, Camp.Mine, which runs learnFromAuras)
  A.After(SETTLE + 0.1, function() B.Dirty("gear") end, "gear: the place settled")
end
-- a place's own word on a biome: true (its gated aura on here), false (it was on as you came in, and went: a read here
-- said otherwise of what its zone carried). 200 places at most: a new one past them takes the place of the one longest
-- unheard of (each place's "seen": the account's count of places heard of when it last was; none, an older version's)
local MAX_PLACES = 200
local function learn(k, key, v)
  local db = learnedDB()
  if type(db[k]) ~= "table" then
    local n, oldest, at = 0, nil, nil
    for pk, set in pairs(db) do
      n = n + 1
      local seen = type(set) == "table" and tonumber(set.seen) or 0
      if not at or seen < at then oldest, at = pk, seen end
    end
    if n >= MAX_PLACES and oldest ~= nil then db[oldest] = nil end
    db[k] = {}
  end
  local set, acct = db[k], A.Acct()
  local count = tonumber(acct.biomeSeen) or 0
  if set.seen ~= count then
    acct.biomeSeen = count + 1
    set.seen = count + 1
  end
  if set[key] ~= v then set[key] = v; B.Dirty("gear") end
end
local function learnFromAuras(_, ids, hidden)
  local k = placeKey()
  if not k then return end
  for b in pairs(gatedNow) do gatedNow[b] = nil end
  for b in pairs(lastNow) do lastNow[b] = nil end
  for id, a in pairs(ids) do
    local key = D.BIOME_GATED[id]
    if key then
      gatedNow[key] = true
      if not (type(a) == "table" and a.exp) then lastNow[key] = true end
    end
  end
  if k ~= settled.key then
    moved(k)
    for b in pairs(lastNow) do settled.had[b] = true end
  end
  for b in pairs(gatedOn) do gatedOn[b] = nil end
  for b in pairs(lastNow) do gatedOn[b] = true end
  if A.Now() - settled.at < SETTLE then return end
  -- (never a biome the data gives this place: kept, it adds nothing and fills the places kept)
  for b in pairs(given) do given[b] = nil end
  fromData(given)
  for key in pairs(gatedNow) do if not given[key] then learn(k, key, true) end end
  -- (a biome this subzone carried from its zone, whose aura was on as you came in and is off now: not here. Never
  -- while an aura of yours can't be read)
  if hidden or not next(settled.had) then return end
  G.Here()
  local had = settled.had
  for key in pairs(had) do
    if not gatedNow[key] and G.carried[key] then learn(k, key, false) end
  end
  -- (judged once a visit: the first read once it settled)
  for key in pairs(had) do had[key] = nil end
end

----------------------------------------------------------------------------
-- a piece's biomes: the data's, else its tooltip's (each item read once)
----------------------------------------------------------------------------
-- a line as its words alone: the numbers (a rank's, an item level's) set aside, the spaces one, lower case
local function shape(t)
  return (t:gsub("%d+[%.,]?%d*", "#"):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""):lower())
end
G.Shape = shape
-- the biome spells' whole texts in your language, by their shape: a tooltip line is theirs only when all of it is
-- (2026-11-23: a 48-letter beginning took every "+spell damage", "mana per 5 sec" and "all resistances" item for a
-- biome piece, since Briarwood Reed's and Enriched Seal's texts begin that way)
local descs
local function descriptions()
  if descs then return descs end
  descs = {}
  local get = C_Spell and C_Spell.GetSpellDescription or GetSpellDescription
  for id, keys in pairs(D.BIOME_SPELLS) do
    local t = type(get) == "function" and plain(call(get, id)) or nil
    if type(t) == "string" and #t > 12 then descs[shape(t)] = keys end
  end
  return descs
end
-- a set bonus line, as the client writes it in your language: "(4) Set: ..." (ITEM_SET_BONUS_GRAY, not yet worn) and
-- "Set: ..." (ITEM_SET_BONUS). Every piece of a set shows its set's bonuses, so a bonus that names a biome would make
-- each lone piece a biome piece (Rotmender's Raiment, 2026-11-23): those lines never count
local function setPattern(fmt)
  if type(fmt) ~= "string" or not fmt:find("%s", 1, true) then return nil end
  local p = fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?%%]", "%%%0")
  p = p:gsub("%%%%d", "%%d+"):gsub("%%%%s", ".*")
  return "^" .. p
end
local SET_LINES = { "^%(%d+%) ", "^Set: " }
for _, fmt in ipairs({ ITEM_SET_BONUS_GRAY, ITEM_SET_BONUS }) do
  local p = setPattern(fmt)
  if p then SET_LINES[#SET_LINES + 1] = p end
end
local function setLine(t)
  for _, p in ipairs(SET_LINES) do if t:find(p) then return true end end
  return false
end
local WORDS = { Forest = "forest", Grassland = "forest", Snowy = "snowy", Haunted = "haunted", Mountainous = "mountainous", Desert = "desert",
  Wasteland = "wasteland", Swamp = "swamp", Marsh = "swamp", Volcanic = "volcanic", Cavernous = "underground", Underground = "underground" }
local known = {} -- [item id] = { biome keys } or false
local knownN = 0
-- items read before the client had their data (its tooltip "Retrieving item information"): [id] = true until
-- GET_ITEM_INFO_RECEIVED for it, which lets their "no biome piece" go and reads them again
local early = {}
G.early = early
local function cached(id)
  if not (C_Item and type(C_Item.IsItemDataCachedByID) == "function") then return true end
  local ok, v = pcall(C_Item.IsItemDataCachedByID, id)
  return not (ok and plain(v) == false)
end
local function readEarly(id)
  if early[id] then return end
  early[id] = true
  if C_Item and type(C_Item.RequestLoadItemDataByID) == "function" then pcall(C_Item.RequestLoadItemDataByID, id) end
end
-- (nil, true: the client has no data for it yet)
local function fromTooltip(id, bag, slot, inv)
  local TI = C_TooltipInfo
  if not TI then return nil end
  if not cached(id) then return nil, true end
  local ok, data
  if inv and type(TI.GetInventoryItem) == "function" then ok, data = pcall(TI.GetInventoryItem, "player", inv)
  elseif bag and type(TI.GetBagItem) == "function" then ok, data = pcall(TI.GetBagItem, bag, slot)
  elseif type(TI.GetItemByID) == "function" then ok, data = pcall(TI.GetItemByID, id) end
  local lines = ok and type(data) == "table" and data.lines or nil
  if type(lines) ~= "table" then return nil, true end
  local out, set = {}, {}
  local ds = descriptions()
  local LT = Enum and Enum.TooltipDataLineType or {}
  for _, l in ipairs(lines) do
    local t, ty = plain(l.leftText), plain(l.type)
    local flavour = ty ~= nil and LT.FlavorText ~= nil and ty == LT.FlavorText
    if type(t) == "string" and not flavour and not setLine(t) then
      -- (the line after its "Equip: " or "Use: ", its cooldown's brackets off)
      local body = t:gsub("^[^:]+: ", ""):gsub("%s*%([^%)]*%)%s*$", "")
      local keys = ds[shape(body)]
      for _, k in ipairs(keys or {}) do set[k] = true end
      -- (the English words, a biome's own: "in Snowy areas", "in Forest and Grassland areas", "in or on Water")
      for a, b in t:gmatch("in (%u%l+) and (%u%l+) areas") do if WORDS[a] then set[WORDS[a]] = true end; if WORDS[b] then set[WORDS[b]] = true end end
      for a, b in t:gmatch("in (%u%l+) or (%u%l+) areas") do if WORDS[a] then set[WORDS[a]] = true end; if WORDS[b] then set[WORDS[b]] = true end end
      for w in t:gmatch("in (%u%l+) areas") do if WORDS[w] then set[WORDS[w]] = true end end
      for w in t:gmatch("[Ii]n (%u%l+) areas") do if WORDS[w] then set[WORDS[w]] = true end end
      if t:find("in or on Water", 1, true) then set.water = true end
    end
  end
  for k in pairs(set) do out[#out + 1] = k end
  table.sort(out)
  return out
end
function G.BiomesOf(id, bag, slot, inv)
  local v = known[id]
  if v ~= nil then return v or nil end
  v = D.BIOME_ITEMS[id]
  if not v then
    local soon
    v, soon = fromTooltip(id, bag, slot, inv)
    if soon then readEarly(id) end
  end
  if v and #v == 0 then v = nil end
  if knownN >= 400 then for k in pairs(known) do known[k] = nil end; knownN = 0 end
  knownN = knownN + 1
  known[id] = v or false
  return v
end
function G.Forget() for k in pairs(known) do known[k] = nil end; knownN = 0; for k in pairs(early) do early[k] = nil end end
local function isBiome(id, inv) return G.BiomesOf(id, nil, nil, inv) ~= nil end
local function hasUse(id)
  if not (C_Item and type(C_Item.GetItemSpell) == "function") then return false end
  local ok, _, sp = pcall(C_Item.GetItemSpell, id)
  return ok and type(plain(sp)) == "number"
end
local function works(biomes, here)
  for _, k in ipairs(biomes or {}) do if here[k] then return k end end
  return nil
end
local function untold(biomes)
  for _, k in ipairs(biomes or {}) do if UNTOLD[k] then return true end end
  return false
end
-- a worn piece kept on: it works here, or one of its biomes can't be told (it may work here: never swapped off)
local function keeps(w, here) return works(w.biomes, here) ~= nil or untold(w.biomes) end
G.Keeps = keeps
-- (and, for Swap for me: while the place settles, a worn piece one of whose biomes' gated aura is on you. The first
-- read once it settled says if that biome is here, and learns the place; taken off before, it never could: a place the
-- data doesn't name, or a biome the data doesn't give it)
local function kept(w, here)
  if keeps(w, here) then return true end
  if settled.key == placeKey() and A.Now() - settled.at >= SETTLE then return false end
  for _, k in ipairs(w.biomes or {}) do if gatedOn[k] then return true end end
  return false
end
-- (kept that way alone: its biome may have gone with the border)
local function graced(w, here) return not keeps(w, here) and kept(w, here) end
-- an item's Unique-Equipped limit (C_Item.GetItemUniquenessByID): { cat, max } or false. The seals share "Seal of
-- Battle (1)", the runes "Rune of Battle (1)"; a plain Unique-Equipped piece is its own category of one. Not kept while
-- the client has no answer yet
local uniq, uniqN = {}, 0
local function limitOf(id)
  local u = uniq[id]
  if u ~= nil then return u end
  if not (C_Item and type(C_Item.GetItemUniquenessByID) == "function") then return false end
  local ok, isUnique, _, count, cat = pcall(C_Item.GetItemUniquenessByID, id)
  if not ok then return false end
  isUnique, count, cat = plain(isUnique), plain(count), plain(cat)
  if isUnique == nil and cat == nil then return false end
  u = false
  if type(cat) == "number" and cat > 0 and type(count) == "number" and count > 0 then u = { cat = "c" .. cat, max = count }
  elseif isUnique == true then u = { cat = "i" .. id, max = 1 } end
  if uniqN >= 400 then for k in pairs(uniq) do uniq[k] = nil end; uniqN = 0 end
  uniqN = uniqN + 1
  uniq[id] = u
  return u
end
local function instant(id)
  local _, _, _, loc, _, cls, sub = call(C_Item.GetItemInfoInstant, id)
  return plain(loc), plain(cls), plain(sub)
end
-- a fishing pole (Enum.ItemClass.Weapon 2, Enum.ItemWeaponSubclass.Fishingpole 20): a plain two-hander worn a moment
-- to fish, never the piece "back" puts on, so what you wore before it stays the one to go back to in both hands
local function tool(id)
  local _, cls, sub = instant(id)
  return cls == 2 and sub == 20
end
-- your bags' free slots (nil: the client can't say): plain bags only, as the game's EquipmentManager counts them (a
-- quiver's, an ammo pouch's, a soul or herb bag's free slots take no shield)
local function freeSlots()
  local f = C_Container and C_Container.GetContainerNumFreeSlots
  if type(f) ~= "function" then return nil end
  local n = 0
  for bag = 0, (NUM_BAG_SLOTS or 4) do
    local free, family = call(f, bag)
    free, family = plain(free), plain(family)
    if type(free) == "number" and (family == nil or family == 0) then n = n + free end
  end
  return n
end

----------------------------------------------------------------------------
-- the pieces now: equipped and in your bags, their biomes, slots, cooldowns
----------------------------------------------------------------------------
local piecePool = {}
function G.Scan()
  local list = G.pieces
  for i = #list, 1, -1 do list[i] = nil end
  local n = 0
  local function addPiece(id, where, bag, slot, inv)
    local biomes = G.BiomesOf(id, bag, slot, inv)
    if not biomes then return nil end
    n = n + 1
    local p = piecePool[n]
    if not p then p = {}; piecePool[n] = p end
    p.id, p.where, p.bag, p.slot, p.inv, p.biomes = id, where, bag, slot, inv, biomes
    p.loc = instant(id)
    p.slots = SLOTS[p.loc or ""]
    p.use = hasUse(id)
    p.limit = limitOf(id)
    local lv = plain(call(C_Item.GetDetailedItemLevelInfo, id))
    p.ilvl = type(lv) == "number" and lv or 0
    local st, du
    if inv then st, du = call(GetInventoryItemCooldown, "player", inv)
    elseif bag and C_Container and C_Container.GetContainerItemCooldown then st, du = call(C_Container.GetContainerItemCooldown, bag, slot) end
    st, du = plain(st) or 0, plain(du) or 0
    p.cdLeft = (type(st) == "number" and type(du) == "number" and du > 1.5) and math.max(0, st + du - A.Now()) or 0
    -- (can you wear it: never the game's "can you use it", false for a piece with no Use)
    p.usable = where == "worn" or S.Usable(id, bag, slot, true)
    -- (a piece not yet bound to you: putting it on asks the game's "bind it to you?", so it is never put on for you)
    local bound
    if where == "bag" and type(C_Item.IsBound) == "function" and ItemLocation and type(ItemLocation.CreateFromBagAndSlot) == "function" then
      local okL, loc = pcall(ItemLocation.CreateFromBagAndSlot, ItemLocation, bag, slot)
      if okL and loc then bound = plain(call(C_Item.IsBound, loc)) end
    end
    p.unbound = bound == false
    list[#list + 1] = p
    return p
  end
  for inv = 1, 18 do
    local id = plain(call(GetInventoryItemID, "player", inv))
    if type(id) == "number" then addPiece(id, "worn", nil, nil, inv) end
  end
  local bags = B.Bags()
  for id, e in pairs(bags) do
    local eq = C_Item and C_Item.IsEquippableItem and A.Yes(C_Item.IsEquippableItem, id)
    if eq then addPiece(id, "bag", e.bag, e.slot)
    -- (the client can't say it is gear before its data is in: read once it is)
    elseif not early[id] and not cached(id) then readEarly(id) end
  end
  return list
end
local function worn(inv) return plain(call(GetInventoryItemID, "player", inv)) end
-- the piece "back" puts on in a slot over a worn biome piece: the one kept for it (a swap of ours, or one you put on by
-- hand), while it is in your bags; nil: none known
function G.Back(inv, wornId)
  local was = inv and homeDB()[inv]
  -- (never a fishing pole an older version kept)
  if was and was ~= wornId and B.Bags()[was] and not tool(was) then return was end
  return nil
end

-- whether a piece may go in a slot as the game allows it, with nothing pushed off unseen: the off hand never under a
-- two-hander, a one-hander there only for one who can dual wield and only over another weapon (never a shield or a
-- held-in-off-hand), a two-hander over an off-hand piece only with a free bag slot for it
local function slotOK(p, inv)
  if inv == 17 then
    local mh = worn(16)
    if mh and instant(mh) == "INVTYPE_2HWEAPON" then return false end
    if p.loc == "INVTYPE_WEAPON" then
      if not A.Yes(CanDualWield) then return false end
      local oh = worn(17)
      if oh and select(2, instant(oh)) ~= 2 then return false end
    end
  end
  if inv == 16 and p.loc == "INVTYPE_2HWEAPON" and worn(17) and freeSlots() == 0 then return false end
  return true
end
-- of a pair's slots, the one that loses least: an empty one, then another biome's piece, then a plain piece with no
-- Use or on cooldown, a ready on-use piece last
local function cost(inv, w)
  local id = worn(inv)
  if not id then return 0 end
  if w then return 1 end
  if not hasUse(id) then return 2 end
  local st, du = call(GetInventoryItemCooldown, "player", inv)
  st, du = plain(st) or 0, plain(du) or 0
  if type(st) == "number" and type(du) == "number" and du > 1.5 and st + du - A.Now() > 0 then return 2 end
  return 3
end
-- a weapon swap Swap for me leaves to a click: why, for /cauras diag; nil: one it may do. It swaps the main hand alone,
-- a one-hander for a one-hander, the off hand as it is: never a two-hander going on or coming off, the off hand, the
-- ranged slot, or a swap that puts the off hand back too (the client's data has no biome two-hander, shield, off hand
-- or ranged piece; one the server sends is a click's)
local ONE_HAND = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true }
local function byClick(rec)
  local inv = rec.inv
  if inv == 18 then return "ranged, by click" end
  if inv ~= 16 and inv ~= 17 then return nil end
  local on, off = rec.equipId and instant(rec.equipId), worn(16)
  if inv == 17 or rec.equip17 or not ONE_HAND[on or ""] or (off and instant(off) == "INVTYPE_2HWEAPON") then
    return "two hands, by click"
  end
  return nil
end

----------------------------------------------------------------------------
-- the suggestions
----------------------------------------------------------------------------
local function swapRec(add, p, inv, kind, biome, off)
  local rec = add()
  rec.key = "gear:" .. kind .. ":" .. inv
  rec.never, rec.neverName = "gear:" .. p.id, L.ItemName(p.id, "this piece")
  rec.item, rec.equipId, rec.unbound = p.id, p.id, p.unbound
  rec.tex, rec.lit = L.ItemIcon(p.id, 134400), true
  rec.word = "Swap"
  -- (off: the off-hand piece a two-hander of ours pushed off, back on with this one-hander in the main hand)
  rec.equip17 = off
  B.Click(rec, "macro", "/equipslot " .. inv .. " item:" .. p.id .. (off and ("\n/equipslot 17 item:" .. off) or ""))
  local name = L.ItemName(p.id, "A piece")
  local old = worn(inv)
  local slotName = SLOT_NAME[inv] or "slot"
  local oldName = old and L.ItemName(old, "your " .. slotName) or nil
  local b = biome and BIOME[biome]
  if kind == "in" then
    rec.name = name
    rec.why = (b and (G.Colored(biome) .. " here") or "Here") .. ": it works here, "
      .. (oldName and (oldName .. " doesn't.") or ("your " .. slotName .. " slot is empty."))
  else
    rec.name = name .. " is ready"
    rec.why = (oldName or "Your piece") .. " is on cooldown; this one works here too."
  end
  rec.clickWord = oldName and ("swap it in for " .. oldName) or "put it on"
  rec.inv, rec.kind, rec.old = inv, kind, old
  -- (a two-hander over an off-hand piece: that piece comes off too, kept for "back")
  if inv == 16 and p.loc == "INVTYPE_2HWEAPON" and worn(17) then rec.old17 = worn(17) end
  rec.biome = biome
  return rec
end
local pickBuf, wornBy, wornCat, catCount = {}, {}, {}, {}
-- (the off-hand piece a two-hander of ours pushed off, the one kept for it in home[17], while that hand stays empty:
-- a one-hander of ours in the main hand puts it back on, "in" or "back". Each character's; let go once the off hand
-- is filled, or either hand is changed by hand)
local function pushed(home, bags)
  local id = A.Char().gearPushed
  if id and id == home[17] and bags[id] and not worn(17) then return id end
  return nil
end
-- (a two-hander and an off-hand piece in one look: the first of them alone, never one put on for the other to push
-- off at the next look; and a two-hander never over an off-hand piece that works here)
local function handsClash(p, inv, taken, here)
  if inv == 17 then return taken.two == true end
  if inv ~= 16 or p.loc ~= "INVTYPE_2HWEAPON" then return false end
  local w = wornBy[17]
  return taken.slot17 ~= nil or (w ~= nil and kept(w, here))
end
-- (a bag piece for here the off hand takes, other than but: its own "in" fills that hand at the next look)
local function offFor(pieces, here, ctxKey, but)
  for _, q in ipairs(pieces) do
    if q.where == "bag" and q.id ~= but and q.usable and works(q.biomes, here) and G.ShowsIn(q.id, ctxKey) then
      for _, inv in ipairs(q.slots or {}) do
        if inv == 17 and (q.loc ~= "INVTYPE_WEAPON" or A.Yes(CanDualWield)) then return true end
      end
    end
  end
  return false
end
-- (a slot "back" may still swap: no "in" took it, or, with Swap for me on, only one for a piece not yet bound. That one
-- is never put on for you, so the piece you wore before goes back on, and it stays offered for a click)
local function backFree(taken, inv)
  local t = taken["slot" .. inv]
  return not t or t == "unbound"
end
-- Swap for me's own notes: the swaps it (or a click) started, [slot] = { id = the piece expected there (false: the slot
-- emptied), t, kind, old }; swaps the game refused, ["id:slot"] = when
local pending, failed = {}, {}
G.failed = failed
-- (slots changed by hand, [slot] = the biomes then (hereSig): each character's, kept over a /reload or a logout, so a
-- reload in the same place never puts back on what you took off)
local function heldDB()
  local c = A.Char()
  if type(c.gearHeld) ~= "table" then c.gearHeld = {} end
  G.held = c.gearHeld
  return c.gearHeld
end
-- (a swap counted refused, or a slot it was to empty still full, kept LATE seconds: the server's answer after the 1.5 s
-- is still ours, never a change by hand)
local late, LATE = {}, 10
-- Water: no event says you swam in or out, so while a water piece is on you or in your bags, a look once a second
-- (out of a fight) marks the gear part when it changes
local wet, wetOn = false, false
local function hasWater()
  for _, p in ipairs(G.pieces) do for _, k in ipairs(p.biomes) do if k == "water" then return true end end end
  return false
end
local function wetLook()
  if not hasWater() then wetOn = false return end
  if not A.Fighting() then
    local now = A.Yes(IsSwimming) or A.Yes(IsSubmerged)
    if now ~= wet then wet = now; B.Dirty("gear") end
  end
  A.After(1, wetLook, "gear: water")
end
B.Add({ key = "gear", part = "gear", order = 400, groups = { "gear" },
  read = function(add, ctx)
    local g = G.Settings()
    if g.on == false then return end
    -- (your auras this refresh: a biome-gated one teaches the place, learnFromAuras)
    if A.Camp and A.Camp.Mine then A.Camp.Mine() end
    local ctxKey = G.Context()
    local here = G.Here()
    wet = here.water ~= nil
    local sig = hereSig(here)
    -- (judged only once the client says where you are: right after a login it may not yet)
    local held = heldDB()
    if placeKey() then for slot, s in pairs(held) do if s ~= sig then held[slot] = nil end end end
    local pieces = G.Scan()
    if not wetOn and hasWater() then wetOn = true; A.After(1, wetLook, "gear: water") end
    local home = homeDB()
    local taken = pickBuf
    for k in pairs(taken) do taken[k] = nil end
    for k in pairs(wornBy) do wornBy[k] = nil end
    for k in pairs(catCount) do catCount[k] = nil end
    for _, p in ipairs(pieces) do if p.where == "worn" then wornBy[p.inv] = p end end
    -- (what is worn by Unique-Equipped category: every slot, the plain pieces too)
    for inv = 1, 18 do
      local id = worn(inv)
      local u = id and limitOf(id)
      wornCat[inv] = u and u.cat or nil
      if u then catCount[u.cat] = (catCount[u.cat] or 0) + 1 end
    end
    -- in, and ready: the bag's pieces for here, best first (ready before on cooldown, then the higher item level).
    -- With Swap for me on, a piece bound to you before one not yet bound: it leaves that one to you, so an unbound
    -- piece never takes the slot from a bound one that works here
    local bound = A.Char().gearAuto == true
    -- (the main hand's back a two-hander: the off hand it empties takes no "in" now, never one clicked on to be pushed
    -- off by the next click. Full bags hold that back: the off hand's "in" shows then)
    local w16 = wornBy[16]
    local was16 = w16 and G.Back(16, w16.id)
    local twoBack = was16 and instant(was16) == "INVTYPE_2HWEAPON" and not kept(w16, here)
      and not (worn(17) and freeSlots() == 0) and G.ShowsIn(w16.id, ctxKey)
    table.sort(pieces, function(a, b)
      if bound and a.unbound ~= b.unbound then return not a.unbound end
      local ca, cb = a.cdLeft or 0, b.cdLeft or 0
      if ca ~= cb then return ca < cb end
      if (a.ilvl or 0) ~= (b.ilvl or 0) then return (a.ilvl or 0) > (b.ilvl or 0) end
      return a.id < b.id
    end)
    for _, p in ipairs(pieces) do
      local biome = works(p.biomes, here)
      if p.where == "bag" and biome and p.usable and p.slots and not taken[p.id] and G.ShowsIn(p.id, ctxKey) then
        -- (the slot: one whose piece doesn't work here, the pair's cheapest; else, for an on-use piece, one whose
        -- piece works here but waits on its cooldown. Never past a Unique-Equipped limit: a second seal only over
        -- the first)
        local u = p.limit
        local target, kind, best, wait
        for _, inv in ipairs(p.slots) do
          local over = false
          if u then
            local n = catCount[u.cat] or 0
            if wornCat[inv] == u.cat then n = n - 1 end
            over = n >= u.max
          end
          if not taken["slot" .. inv] and not over and slotOK(p, inv) and not (inv == 17 and twoBack and backFree(taken, 16))
            and not handsClash(p, inv, taken, here) then
            local w = wornBy[inv]
            if not (w and kept(w, here)) then
              local c = cost(inv, w)
              if not best or c < best then target, kind, best = inv, "in", c end
            elseif not target and w.use and p.use and (w.cdLeft or 0) > 35 and (p.cdLeft or 0) == 0 then
              target, kind = inv, "ready"
            end
            if w and graced(w, here) then wait = true end
          end
        end
        -- (a pair's slot kept only while the place settles: never past it into one that loses more than that piece
        -- would (cost 1), a plain piece or a ready on-use one; it may be the one to go once the place settles)
        if wait and kind == "in" and best > 1 then target = nil end
        if target then
          taken[p.id], taken["slot" .. target] = true, (bound and p.unbound) and "unbound" or true
          local was = wornCat[target]
          if was then catCount[was] = catCount[was] - 1 end
          wornCat[target] = u and u.cat or nil
          if u then catCount[u.cat] = (catCount[u.cat] or 0) + 1 end
          local two = target == 16 and p.loc == "INVTYPE_2HWEAPON"
          if two then taken.two = true end
          local off = target == 16 and not two and pushed(home, B.Bags()) or nil
          if off and offFor(pieces, here, ctxKey, p.id) then off = nil end
          swapRec(add, p, target, kind, biome, off)
        end
      end
    end
    -- back: a worn biome piece that works nowhere here (and can be told), with the piece you wore before it in your
    -- bags; a two-hander's off-hand piece back on with it, only when what goes back in the main hand is no two-hander.
    -- A two-hander back over an off-hand piece pushes that piece to the bags: only with a free bag slot for it, as an
    -- "in" asks (full bags: the game refuses it, at every border)
    local bags = B.Bags()
    for inv, w in pairs(wornBy) do
      local was = G.Back(inv, w.id)
      local over17 = was and inv == 16 and instant(was) == "INVTYPE_2HWEAPON" and worn(17) or nil
      -- (never the off hand's while the main hand's back is a two-hander that goes now: it would push that one off)
      if not kept(w, here) and was and not (over17 and freeSlots() == 0) and backFree(taken, inv) and G.ShowsIn(w.id, ctxKey)
        and not (inv == 17 and twoBack and backFree(taken, 16)) then
        local rec = add()
        rec.key = "gear:back:" .. inv
        rec.never, rec.neverName = "gear:" .. w.id, L.ItemName(w.id, "this piece")
        rec.item, rec.equipId = w.id, was
        rec.tex, rec.lit, rec.word = L.ItemIcon(was, 134400), true, "Swap"
        local macro = "/equipslot " .. inv .. " item:" .. was
        local was17 = inv == 16 and instant(was) ~= "INVTYPE_2HWEAPON" and (w.loc == "INVTYPE_2HWEAPON" or pushed(home, bags))
          and home[17] or nil
        if was17 and bags[was17] and not worn(17) then
          rec.equip17 = was17
          macro = macro .. "\n/equipslot 17 item:" .. was17
        end
        B.Click(rec, "macro", macro)
        rec.name = L.ItemName(was, "Your piece") .. " back on"
        rec.why = "No biome here for " .. L.ItemName(w.id, "your biome piece") .. "."
        rec.clickWord = "swap back"
        rec.inv, rec.kind, rec.old = inv, "back", w.id
        -- (the off-hand piece it pushes off: a swap of ours too, never a change by hand)
        rec.old17 = over17
      end
    end
  end,
  -- (a swap clicked or done for you: what it should put where, so its PLAYER_EQUIPMENT_CHANGED is known as ours. The
  -- piece it replaced is kept for "back" only once the game has made the swap)
  used = function(rec)
    local t = A.Now()
    -- (off: the off-hand piece a two-hander pushes off with it, so its main hand's change knows one was worn)
    pending[rec.inv] = { id = rec.equipId, t = t, kind = rec.kind, old = rec.old, off = rec.old17 }
    if rec.old17 then pending[17] = { id = false, t = t, kind = rec.kind, old = rec.old17 } end
    if rec.equip17 then pending[17] = { id = rec.equip17, t = t, kind = "back" } end
    A.After(0.8, function() B.Dirty("gear") end, "gear: after a swap")
    -- (no change in 1.5 s: the game refused it, a Unique-Equipped limit, full bags; not tried again for a minute or
    -- until you move to another place)
    A.After(1.6, function()
      local now = A.Now()
      for slot, e in pairs(pending) do
        if now - e.t >= 1.5 then
          pending[slot] = nil
          -- (a slot a two-hander empties, its off hand, as late as the two-hander: id false)
          if (worn(slot) or false) ~= e.id then
            late[slot] = e
            if e.id then
              failed[e.id .. ":" .. slot] = now
              -- (its minute up, a look again: Swap for me tries it then with no other refresh, A12)
              A.After(60.1, function() B.Dirty("gear") end, "gear: a refused swap's minute")
            end
          end
        end
      end
      B.Dirty("gear")
    end, "gear: a swap refused")
  end,
  tip = function(tt, rec)
    local p
    for _, x in ipairs(G.pieces) do if x.id == rec.item then p = x end end
    if p and p.biomes then
      tt:AddLine("Biomes: " .. G.ColoredList(p.biomes), C.DIM[1], C.DIM[2], C.DIM[3], true)
      if p.cdLeft and p.cdLeft > 0 then tt:AddLine(string.format("Cooldown: %d:%02d", math.floor(p.cdLeft / 60), math.floor(p.cdLeft % 60)), C.WARN[1], C.WARN[2], C.WARN[3]) end
    end
    if p and p.use and (rec.inv == 13 or rec.inv == 14) and rec.kind ~= "back" then
      tt:AddLine("An on-use trinket waits 30 s after it is put on.", C.DIM[1], C.DIM[2], C.DIM[3], true)
    end
    local swaps = A.Char().gearAuto == true
    if rec.unbound and rec.kind ~= "back" then
      tt:AddLine("Putting it on binds it to you, so Swap for me leaves this one to you.", C.WARN[1], C.WARN[2], C.WARN[3], true)
    elseif swaps and byClick(rec) then
      tt:AddLine("Swap for me leaves this one to you.", C.DIM[1], C.DIM[2], C.DIM[3], true)
    end
    -- (off for this character: where it is turned on)
    if not swaps then tt:AddLine("Swap for me is off: Biome gear tab.", C.DIM[1], C.DIM[2], C.DIM[3], true) end
  end,
  -- (the right-click: where this piece's swaps show; the bar's own Never above it is this piece's Never)
  menu = function(root, rec)
    local id = rec.item
    if not id then return end
    if root.CreateTitle then root:CreateTitle("Show it in") end
    for _, c in ipairs(G.CONTEXTS) do
      local key = c[1]
      root:CreateCheckbox(c[2], function() return G.ShowsIn(id, key) end,
        A.Safe(function() G.SetShow(id, key, not G.ShowsIn(id, key)) end, "biome gear: show it in"))
    end
  end,
})

-- a slot's piece changed (PLAYER_EQUIPMENT_CHANGED's slot): ours when it is what a swap of ours expected, within 2 s;
-- else changed by hand. Ours: the piece it replaced is kept for "back" (a plain one, never a fishing pole), and a swap
-- back keeps the piece it put on (an off hand it emptied, none). By hand: Swap for me leaves that slot alone while the
-- biomes here stay the same, and a plain piece put on (never a fishing pole) is the one "back" brings back from now on
local function ours(slot, e)
  local home, c = homeDB(), A.Char()
  -- (the off hand a swap of ours filled or emptied, or the main hand's back: what it pushed off let go, unless it
  -- is a two-hander's "in" pushing your own off-hand piece off now)
  if slot == 17 or (slot == 16 and e.kind == "back") then c.gearPushed = nil end
  if e.kind == "back" then home[slot] = e.id or nil
  elseif e.old and not isBiome(e.old) and not tool(e.old) then
    home[slot] = e.old
    if slot == 17 and e.id == false then c.gearPushed = e.old end
    -- (a two-hander of ours over a plain one-hander with no off-hand piece beside it: what you wore had none, so none
    -- goes back on with it)
    if slot == 16 and not e.off and e.id and instant(e.id) == "INVTYPE_2HWEAPON" and instant(e.old) ~= "INVTYPE_2HWEAPON" then
      home[17], c.gearPushed = nil, nil
    end
  end
end
-- (what was on you as you came in no longer says what this place is once a piece behind its gated aura comes off: a
-- change by hand, any biome; a swap of ours, the biomes of the piece it took off alone. An "in" keeps them all (a
-- piece that works here stays on), so a read there still judges the place)
local function hadGoes(e)
  local had = settled.had
  if e then
    if e.old then for _, b in ipairs(G.BiomesOf(e.old) or {}) do had[b] = nil end end
    return
  end
  for b in pairs(had) do had[b] = nil end
end
local function equipChanged(_, slot)
  slot = plain(slot)
  if type(slot) ~= "number" then hadGoes(nil); B.Dirty("gear") return end
  local now = worn(slot)
  local e, l = pending[slot], late[slot]
  late[slot] = nil
  -- (the swap of ours this change is: within 2 s of it, or the server's answer later than the 1.5 s a refusal waits
  -- for, A11; an off hand a two-hander emptied too)
  local soon = e ~= nil and A.Now() - e.t <= 2
  local mine
  if soon then
    if (now or false) == e.id then mine = e end
  elseif l and (now or false) == l.id and A.Now() - l.t <= LATE then
    mine = l
  end
  hadGoes(mine)
  if mine and soon then
    pending[slot] = nil
    ours(slot, e)
  elseif mine then
    if l.id then failed[l.id .. ":" .. slot] = nil end
    ours(slot, l)
  elseif not soon then
    pending[slot] = nil
    heldDB()[slot] = hereSig(G.Here())
    -- (either hand by hand: an off hand a two-hander of ours pushed off is yours to put back from now on. Never a
    -- fishing pole a moment, or that biome two-hander back on)
    if slot == 17 or (slot == 16 and not (now and instant(now) == "INVTYPE_2HWEAPON" and (tool(now) or isBiome(now, 16)))) then
      A.Char().gearPushed = nil
    end
    -- (a plain two-hander on by hand forgets no off hand: one worn a moment, a fishing pole, leaves it to go back to,
    -- and "back" never puts a shield on beside a two-hander)
    if now and not isBiome(now, slot) and not tool(now) then homeDB()[slot] = now end
    for k in pairs(failed) do failed[k] = nil end
  end
  B.Dirty("gear")
end

----------------------------------------------------------------------------
-- Swap for me: out of a fight, the bar's gear suggestions done without a click (off by default)
----------------------------------------------------------------------------
local lastAuto, queued = 0, false
local auto
-- (one look again later, never two queued)
local function later(seconds)
  if queued then return end
  queued = true
  A.After(seconds, function() queued = false; auto() end, "gear: swap for me")
end
-- (a cast or channel: any answer at all, a secret one too, is one going on)
local function busy(fn)
  local v = call(fn, "player")
  if issecretvalue and issecretvalue(v) then return true end
  return v ~= nil
end
-- (what it last did, or why it waited or left a slot, and when: for /cauras diag. A swap's own 3 s spacing, or
-- nothing on the bar, leaves the last word as it was)
local last = { what = nil, at = 0 }
G.last = last
local function noted(what) last.what, last.at = what, A.Now() end
function auto()
  if A.Char().gearAuto ~= true then noted("off") return end
  if A.Fighting() then noted("waited: fight") return end
  -- (never while dead, a ghost, on a taxi, in a vehicle or a cinematic: the bar is hidden then, and the game refuses)
  if B.Away and B.Away() then noted("waited: " .. (B.AwayWhy and B.AwayWhy() or "away")) return end
  -- (after a fight, only once the bar has read again: what it offered before the pull may be another place's. Never
  -- while the client keeps it from reading; its read calls this again)
  if B.Blocked() or not B.ReadSinceFight() then noted("waited: the bar's read") return end
  if busy(UnitCastingInfo) or busy(UnitChannelInfo) then noted("waited: casting"); later(1) return end
  local wait = 3 - (A.Now() - lastAuto)
  if wait > 0 then later(wait) return end
  local sig = hereSig(G.Here())
  local held = heldDB()
  local now = A.Now()
  local why
  -- (the gear part's records, past its icons too: three it leaves to you never keep it from a fourth)
  for _, rec in ipairs(B.Offered("gear") or {}) do
    local id = rec.equipId
    local refused = id and failed[id .. ":" .. rec.inv]
    if refused and now - refused >= 60 then failed[id .. ":" .. rec.inv] = nil; refused = nil end
    -- (left to you: a weapon swap past the main hand's one-hander for a one-hander, a slot you changed by hand here, a
    -- piece not yet bound to you, a swap the game refused)
    local hands = byClick(rec)
    if id and not hands and held[rec.inv] ~= sig and not refused and not (rec.unbound and rec.kind ~= "back")
      and C_Item and C_Item.EquipItemByName and not pending[rec.inv] then
      lastAuto = now
      if pcall(C_Item.EquipItemByName, id, rec.inv) then
        if rec.p and rec.p.used then rec.p.used(rec) end
        noted("put " .. id .. " on " .. rec.inv)
      else noted("left slot " .. rec.inv .. ": the game's swap failed") end
      return
    end
    if not why then
      local slot = "left slot " .. tostring(rec.inv) .. ": "
      why = (hands and (slot .. hands)) or (held[rec.inv] == sig and (slot .. "changed by hand"))
        or (refused and (slot .. "refused " .. tostring(id)))
        or ((rec.unbound and rec.kind ~= "back") and (slot .. tostring(id) .. " not bound"))
        or (pending[rec.inv] and (slot .. "a swap on its way")) or (slot .. "no swap")
    end
  end
  if why then noted(why) end
end
G.Auto = auto

-- /cauras diag: Swap for me, the bar's gear, the biomes here, what it last did; then each biome piece's gates (item ids
-- and numbers only, never a name)
local function yn(v) return v and "yes" or "no" end
function G.DiagLines()
  local here = G.Here()
  local keys = {}
  for _, b in ipairs(D.BIOMES) do if here[b.key] then keys[#keys + 1] = b.key end end
  local one = string.format("Swap for me: %s; bar gear %s; here %s; icons %d; last %s",
    A.Char().gearAuto == true and "on" or "off", G.Settings().on ~= false and "on" or "off",
    #keys > 0 and table.concat(keys, ",") or "none", #(B.Shown("gear") or {}),
    last.what and string.format("%s, %d s ago", last.what, math.floor(A.Now() - last.at)) or "never")
  local ctxKey = G.Context()
  local parts = {}
  for _, p in ipairs(G.Scan()) do
    if #parts >= 6 then break end
    local u
    if C_Item and type(C_Item.IsUsableItem) == "function" then
      local ok, v = pcall(C_Item.IsUsableItem, p.id)
      if ok then u = plain(v) end
    end
    -- (back: the piece kept to go back on in its slot; a bag piece's, its first slot's that has one)
    local back
    if p.where == "worn" then back = G.Back(p.inv, p.id)
    else for _, inv in ipairs(p.slots or {}) do back = back or G.Back(inv, nil) end end
    parts[#parts + 1] = string.format("Piece %d %s: works here %s; wear %s (IsUsableItem %s); bound %s; shows here %s; back %s",
      p.id, p.where == "worn" and ("worn " .. tostring(p.inv)) or "bag", yn(works(p.biomes, here)), yn(p.usable), tostring(u),
      yn(not p.unbound), yn(G.ShowsIn(p.id, ctxKey)), back and tostring(back) or "none")
  end
  local n = 0
  for _ in pairs(early) do n = n + 1 end
  parts[#parts + 1] = "read early " .. n
  return { one, table.concat(parts, " / ") }
end

function G:Init()
  heldDB()
  A.Camp.Watch(learnFromAuras)
  for _, ev in ipairs({ "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD" }) do
    A.On(ev, function()
      placeMoved()
      for k in pairs(failed) do failed[k] = nil end
      B.Dirty("gear")
    end)
  end
  A.On("PLAYER_EQUIPMENT_CHANGED", equipChanged)
  for _, ev in ipairs({ "BAG_UPDATE_COOLDOWN", "MIRROR_TIMER_START", "MIRROR_TIMER_STOP", "BAG_UPDATE_DELAYED" }) do
    A.On(ev, function() B.Dirty("gear") end)
  end
  A.On("PLAYER_LEVEL_UP", function() G.Forget(); B.Dirty("gear") end)
  A.On("PLAYER_REGEN_ENABLED", function() A.After(1.5, auto, "gear: swap for me") end)
  -- (off a flight path: a look at once, the swaps the flight waited out done while you stand still)
  A.On("PLAYER_CONTROL_GAINED", function() B.Dirty("gear") end, "gear: control back")
  -- (an item's data in: one read before it had them is read again)
  A.On("GET_ITEM_INFO_RECEIVED", function(_, id)
    id = plain(id)
    if type(id) ~= "number" or not early[id] then return end
    early[id] = nil
    if known[id] == false then known[id] = nil end
    B.Dirty("gear")
  end, "gear: an item's data")
end
