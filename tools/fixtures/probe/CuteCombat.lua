
CuteCombatDB = {
	["keyed"] = true,
	["warnAsked"] = true,
	["settings"] = {
		["role"] = "tank",
		["where"] = "always",
		["takeShared"] = true,
	},
	["mobs"] = {
		["e:663"] = {
			["key"] = "e:663",
			["name"] = "Lucifron",
			["plan"] = {
				["warn"] = true,
				["events"] = {
					{
						["aim"] = "p:Helga",
						["text"] = "Decurse Bjørn, then { stack } -- behind",
					}, -- [1]
					{
						["aim"] = "r:Brann,Orren,Tove",
						["text"] = "Kick",
					}, -- [2]
				},
			},
			["lastPull"] = {
				["when"] = 1791100000,
				["dur"] = 187.4,
				["from"] = {
					["Orren-ForeverNormal"] = true,
				},
				["lines"] = {
					{
						["t"] = 41.2,
						["dead"] = "Tove",
						["amount"] = 2140,
					}, -- [1]
				},
			},
		},
	},
	["shared"] = {
		["e:663"] = {
			["from"] = "Brann-ForeverNormal",
			["when"] = 1791100500,
		},
	},
	["diag"] = {
		["v"] = "0.7.1",
		["when"] = 1791100000,
		["secs"] = 187,
		["boss"] = "Blutfürst Mandokir",
		["casts"] = 31,
		["idPlain"] = 4,
		["idSecret"] = 27,
		["unitSecret"] = 0,
		["namePlain"] = 31,
		["nameSecret"] = 0,
		["mobs"] = 3,
		["noName"] = 1,
		["combatHidden"] = 0,
		["threatHidden"] = 2,
		["threatOff"] = 1,
		["hits"] = 412,
		["hitsPlain"] = 0,
		["hitsSecret"] = 412,
		["kept"] = 0,
		["meter"] = "damage meter off",
		["spells"] = 0,
		["never"] = 0,
		["meterOn"] = false,
		["aimed"] = 2,
		["named"] = 0,
		["maybe"] = 1,
		["unnamed"] = 5,
		["left"] = 0,
		["unplaced"] = 0,
		["learned"] = 1,
		["warned"] = 3,
		["said"] = 1,
		["blocked"] = 0,
		["thinned"] = 0,
		["auras"] = 6,
		["auraSecret"] = 1,
		["auraNoSrc"] = 2,
		["auraPlayers"] = 4,
		["auraCapped"] = 0,
		["auraUnsure"] = 3,
		["auraUnitHidden"] = 5,
		["auraByLook"] = 3,
		["auraLooks"] = 2,
		["auraDropped"] = 1,
		["ratio"] = 0.75,
		["lastTarget"] = "Helga",
		["Helga"] = 3,
		["byPlayer"] = {
			["Tove"] = 2,
		},
	},
	["errors"] = {
		{
			["msg"] = "after the fight: pooling: Interface/AddOns/CuteCombat/Pool.lua:120: attempt to index local 'lp' (a nil value)",
			["v"] = "0.7.1",
			["at"] = 1791100031,
		}, -- [1]
		{
			["msg"] = "CHAT_MSG_ADDON: Interface/AddOns/CuteCombat/Share.lua:365: bad sender \"Bjørn-ForeverNormal\" (Player-5139-00A1B2C3)\nHelga said so, UnitName too",
			["stack"] = "in function <Interface/AddOns/CuteCombat/Share.lua:358>, called by Helga",
			["v"] = "0.7.1",
			["at"] = 1791100092,
			["who"] = "Tove",
		}, -- [2]
		{
			["v"] = "0.7.1",
			["at"] = 1791100093,
		}, -- [3]
	},
}
