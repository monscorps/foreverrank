#!/usr/bin/env python3
"""Pictures of Cute Combat's window, drawn from its real layout.

  python3 -I tools/cutecombat/window_pics.py [outdir]      PNGs of every view (default: a temp folder), to look at
  python3 -I tools/cutecombat/window_pics.py --page        also writes the window into mock.html (between the
                                                            @window markers), which render.py turns into the page's picture

How: the harness's mock client keeps every size and anchor the addon sets. A scenario appended to a copy of harness.lua
builds a believable boss, opens each view and writes every shown widget's rectangle, text and colour as JSON; this
script draws them as HTML and lets headless Chrome take the pictures. The positions are the addon's own; the fonts are
the nearest the Mac has. Python 3 standard library only."""
import html, json, os, re, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
ICONS = {  # the mock gives spell 4101 the texture 130000 + 4101: its icon on Wowhead's image CDN, as the site's
    4101: "spell_fire_selfdestruct", 4102: "spell_shadow_shadowbolt", 4103: "spell_fire_fireball02", 4104: "spell_holy_powerwordshield",
    4105: "spell_fire_soulburn", 4106: "spell_fire_meteorstorm", 4107: "ability_warrior_sunder",
    4108: "spell_shadow_darkritual", 4109: "spell_fire_firebolt", "note": "inv_misc_note_01", "melee": "ability_meleedamage", "question": "inv_misc_questionmark",
}
MARK = {1: "background:#f2d22e;clip-path:polygon(50% 0,62% 36%,100% 38%,70% 60%,80% 100%,50% 76%,20% 100%,30% 60%,0 38%,38% 36%)",
        2: "background:#f08c28;border-radius:50%", 3: "background:#b05ad8;transform:rotate(45deg) scale(.72)",
        4: "background:#3fd24a;clip-path:polygon(50% 4%,100% 96%,0 96%)", 5: "background:#c9d6e4;border-radius:50% 0 50% 50%",
        6: "background:#3aa0f0", 7: "background:#e03c32;clip-path:polygon(20% 0,50% 30%,80% 0,100% 20%,70% 50%,100% 80%,80% 100%,50% 70%,20% 100%,0 80%,30% 50%,0 20%)",
        8: "background:#f2f2f2;border-radius:45% 45% 30% 30%"}

SCENARIO = r'''
scenario("pictures of the window", function()
  local c = raidOf({ name = "Helga", zone = "Emberdeep", sub = "The Cinder Hall", instance = "raid", plainIdentity = true })
  c.instance = { name = "Emberdeep", id = 901, diffName = "Normal" }
  local K = c.K
  local P, W = K.Plan, K.Window
  c.spell(4101, "Flame Wave", 2, { school = 4 })
  c.spell(4102, "Shadow Volley", 3, { school = 32 })
  c.spell(4103, "Molten Spit", 1.5, { school = 4 })
  c.spell(4104, "Cinder Shell", 0, { noMeter = true, never = true })
  c.spell(4105, "Searing Brand", 0, { school = 4 })
  c.spell(4107, "Sunder Armor", 0, { school = 1 })
  -- (a heal: it damages nobody, so the game's meter never names it; and what an add casts)
  c.spell(4108, "Dark Mending", 2.5, { noMeter = true })
  c.spell(4109, "Firebolt", 1.5, { school = 4 })
  local imp = c.mob("Cinder Imp", {})
  local function addsAt(t)
    c.at(t, function()
      imp.tokens = { "nameplate1" }; c.units.nameplate1 = imp; c.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
      for i = 2, 3 do c.mob("Cinder Imp", { "nameplate" .. i }); c.fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i) end
      c.mob("Imp Overseer", { "nameplate4" }, { class = "elite" }); c.fire("NAME_PLATE_UNIT_ADDED", "nameplate4")
    end)
    c.at(139, function()
      imp.tokens = {}
      for i = 1, 4 do c.units["nameplate" .. i] = nil; c.fire("NAME_PLATE_UNIT_REMOVED", "nameplate" .. i) end
    end)
  end
  -- (who is what: the leader tanks, the other two are ranged)
  c.units.raid1.class, c.units.raid1.role = "WARRIOR", "TANK"
  c.units.raid2.class = "MAGE"
  c.units.raid3.class = "HUNTER"
  -- (the leader tanks it: it is her target before the pull, and its health is read then)
  local boss = c.mob("Pyrelord Vexa", { "boss1", "target" }, { class = "worldboss", ctype = "Elemental", hp = 1240000 })
  c.fire("PLAYER_TARGET_CHANGED")
  local enc = { id = 9911, name = "Pyrelord Vexa" }
  for pull = 1, 3 do
    -- (what the last pull left on the raid has worn off by the next)
    for unit in pairs(c.auras) do c.auras[unit] = nil end
    c.pull(150, enc)
    for t = 22, 96, 19 do c.cast(t, boss, c.spells[4101], { hits = { { "raid1", 3100 }, { "raid2", 3250 }, { "raid3", 3400 } } }) end
    for t = 30, 96, 32 do c.cast(t, boss, c.spells[4102], { hits = { { "raid2", 2100 }, { "raid3", 2180 } } }) end
    for _, t in ipairs({ 15, 43, 58, 89 }) do c.cast(t, boss, c.spells[4103], { hits = { { "raid2", 1200 + pull * 10 } } }) end
    c.instant(100, boss, c.spells[4104])
    c.cast(50, boss, c.spells[4108], {})
    addsAt(46)
    -- (what the group did to each, as the game's meter tells it after the fight)
    c.dealt(boss, 890000 + pull * 12000)
    c.dealt(imp, 63000)
    c.dealt({ name = "Imp Overseer", class = "elite" }, 81000)
    c.cast(53, imp, c.spells[4109], { hits = { { "raid3", 640 } } })
    for t = 12, 96, 40 do c.debuff(t, { "raid2", "raid3" }, c.spells[4105], { from = boss, kind = "Magic", dur = 12 }) end
    c.debuff(18, "raid1", c.spells[4107], { from = boss, dur = 30, stacks = 1 })
    c.stack(27, "raid1", c.spells[4107], 2)
    c.stack(36, "raid1", c.spells[4107], 3)
    c.at(101, function() c.K.Fight.Mark("shell up") end)
    c.melee(boss, 2, 140, 2, "raid1", 900)
    c.finish()
    c.to(c.clock + 30)
  end
  noErrors(c)
  local m = c.mobEntry("e:9911")
  local function abil(id, kind) for _, a in ipairs(m.abil) do if a.id == id and (not kind or a.kind == kind) then return a end end end
  local wave, mend, shell, brand = abil(4101), abil(4102), abil(4104), abil(4105)
  check(wave ~= nil and mend ~= nil and shell ~= nil, "the picture's boss has its abilities")
  P.SetAbility(m, wave, "act", "move"); P.SetAbility(m, wave, "mark", 4)
  P.SetAbility(m, mend, "act", "kick"); P.SetAbility(m, mend, "aim", "r:Orren,Brann")
  if brand then P.SetAbility(m, brand, "act", "dispel"); P.SetAbility(m, brand, "aim", "healer") end
  P.AddEvent(m, { name = "Pre-pot", at = 10, act = "potion" })
  P.AddEvent(m, { name = "Adds spawn", at = 45, every = 60, act = "adds", aim = "tank", mark = 8 })
  local ph = shell and P.AddPhase(m, { name = "Phase 2", how = "ability", k = shell.k })
  if ph then
    P.AddEvent(m, { name = "Shell is up", at = 0, phase = ph.id, act = "stop" })
    P.AddEvent(m, { name = "Embers", at = 12, every = 20, phase = ph.id, act = "spread" })
    W.Open("e:9911"); W.Relearn(m)
  end
  -- (two more bosses in the list)
  local db = K.DB()
  db.mobs["e:9912"] = { key = "e:9912", name = "Warden Halrik", boss = 9912, pulls = 3, secs = 400, last = (m.last or 0) - 100, abil = {} }
  db.mobs["e:9913"] = { key = "e:9913", name = "Gravemaw", boss = 9913, pulls = 1, secs = 95, last = (m.last or 0) - 200, abil = {} }

  local out = {}
  local function esc(t) return (tostring(t):gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n")) end
  local function col(x) return x and table.concat({ x[1] or 1, x[2] or 1, x[3] or 1, x[4] or 1 }, ",") or "" end
  local function snap(title, root)
    root = root or W.frame
    local items = {}
    local function depth(o) local d, p = 0, o; while p and p ~= root do d = d + 1; p = p.__parent end return d end
    local function inside(o)
      local p = o
      while p do if p.__shown == false then return false end if p == root then return true end p = p.__parent end
      return false
    end
    -- (how much of it shows: its own alpha and every frame's above it; nothing at all is not drawn)
    local function alphaOf(o)
      local a, p = 1, o
      while p do a = a * (type(p.__alpha) == "number" and p.__alpha or 1); if p == root then break end; p = p.__parent end
      return a
    end
    local function clipOf(o)
      local p = o.__parent
      while p and p ~= root do if p.__kind == "ScrollFrame" then return p end p = p.__parent end
      return root
    end
    for _, o in ipairs(c.frames) do
      if inside(o) and o ~= root then
        local kind, what = o.__kind, nil
        if kind == "Texture" and o.__layer == "HIGHLIGHT" then what = nil
        elseif kind == "Texture" and (o.__color or o.__tex) then what = o.__color and "color" or "tex"
        elseif kind == "FontString" and (o.__text or "") ~= "" then what = "text"
        elseif kind == "EditBox" then what = "EditBox"
        elseif o.__bdc then what = "box" end
        if what and alphaOf(o) <= 0 then what = nil end
        if what then
          local ok, l, r, t, b = pcall(rectOf, o, root)
          if ok and l then
            -- (inside a list that is scrolled: drawn where the scroll has it)
            local sf = clipOf(o)
            if sf ~= root and type(sf.__scroll) == "number" then t, b = t + sf.__scroll, b + sf.__scroll end
            local cl, cr, ct, cb = rectOf(sf, root)
            if not (r < cl or l > cr or t < cb or b > ct) then
              items[#items + 1] = ('{"k":"%s","a":%.2f,"d":%d,"l":%.1f,"r":%.1f,"t":%.1f,"b":%.1f,"cl":%.1f,"cr":%.1f,"ct":%.1f,"cb":%.1f,"text":"%s","size":%d,"j":"%s","col":[%s],"bd":[%s],"edge":[%s],"tex":"%s"}'):format(
                what, alphaOf(o), depth(o), l, r, -t, -b, cl, cr, -ct, -cb, esc(o.__text or ""), o.__fontSize or 12, esc(o.__justify or ""),
                col(o.__color or o.__tc), col(o.__bdc), col(o.__bdb), esc(o.__tex or ""))
            end
          end
        end
      end
    end
    out[#out + 1] = ('{"title":"%s","w":%d,"h":%d,"items":[%s]}'):format(esc(title), root.__w, root.__h, table.concat(items, ","))
  end
  W.Open("e:9911", "time"); snap("list")
  -- (and the list's end: the phase's bar, the uses under it, what cannot be timed)
  do
    local _, most = W.scroll.bar:GetMinMaxValues()
    W.scroll.bar:SetValue(math.max(0, (most or 0) - 150)); snap("list-phase")
    W.scroll.bar:SetValue(most or 0); snap("list-end")
    W.scroll.bar:SetValue(0)
  end
  c.spell(4106, "Cinder Rain", 0, { school = 4 })
  click(W.addSpell); snap("add-a-spell")
  W.ed.spellBox:SetText("4106"); click(W.ed.addBtn); snap("your-spell-open")
  click(winRow(W, function(r) return r.line.a and r.line.a.id == 4106 end).btn); pick(c, "Move")
  click(W.ed.done)
  W.scroll.bar:SetValue(0)
  snap("list-with-your-spell")
  local mineA
  for _, x in ipairs(m.abil) do if x.id == 4106 then mineA = x end end
  K.Learn.RemoveSpell(m, mineA)
  local row = winRow(W, function(r) return r.line.a == wave end)
  click(row.cog); snap("line-open"); click(W.ed.done)
  W.Open("e:9911", "last"); snap("last-pull")
  W.Open("e:9911", "tactic"); snap("tactic")
  W.Open(nil, "options"); W.optOpen = "overlay"; W.Refresh(); snap("options")
  -- the two overlays, 42 seconds into the next pull: the fight so far, and what comes
  W.frame:Hide()
  for unit in pairs(c.auras) do c.auras[unit] = nil end
  c.pull(150, enc)
  for t = 22, 96, 19 do c.cast(t, boss, c.spells[4101], { hits = { { "raid1", 3100 }, { "raid2", 3250 }, { "raid3", 3400 } } }) end
  c.cast(30, boss, c.spells[4102], { cutAt = 1.4 })
  for _, t in ipairs({ 15, 43, 58, 89 }) do c.cast(t, boss, c.spells[4103], { hits = { { "raid2", 1240 } } }) end
  for t = 12, 96, 40 do c.debuff(t, { "raid2", "raid3" }, c.spells[4105], { from = boss, kind = "Magic", dur = 12 }) end
  c.debuff(18, "raid1", c.spells[4107], { from = boss, dur = 30, stacks = 1 })
  c.stack(27, "raid1", c.spells[4107], 2)
  c.stack(36, "raid1", c.spells[4107], 3)
  c.melee(boss, 2, 140, 2, "raid1", 900)
  addsAt(39)
  c.at(42.2, function()
    c.update()
    snap("overlay-casts", c.env.CuteCombatStrip)
    snap("overlay-next", c.env.CuteCombatNext)
  end)
  c.finish()
  local f = io.open(PICS_OUT, "w"); f:write("[" .. table.concat(out, ",\n") .. "]"); f:close()
end)
'''


def rich(t):
    t = re.sub(r"\|T[^|]*RaidTargetingIcon_(\d)[^|]*\|t", lambda m: "\x01%s\x02" % m.group(1), t)
    t = re.sub(r"\|T.-\|t", "", t)
    out, pos, opened = "", 0, False
    for m in re.finditer(r"\|c[0-9a-fA-F]{2}([0-9a-fA-F]{6})|\|r", t):
        out += html.escape(t[pos:m.start()]); pos = m.end()
        if opened: out += "</span>"; opened = False
        if m.group(1): out += '<span style="color:#%s">' % m.group(1); opened = True
    out += html.escape(t[pos:]) + ("</span>" if opened else "")
    out = re.sub("\x01(\\d)\x02", lambda m: '<span style="display:inline-block;width:11px;height:11px;vertical-align:-1px;%s"></span>' % MARK[int(m.group(1))], out)
    return re.sub(r"&lt;secret:(.*?)&gt;", r"\1", out)


def css(col):
    r, g, b, a = (col + [1, 1, 1, 1])[:4]
    return "rgba(%d,%d,%d,%.2f)" % (round(r * 255), round(g * 255), round(b * 255), a)


def clip(it):
    t = max(0, it["ct"] - it["t"]); b = max(0, it["b"] - it["cb"]); l = max(0, it["cl"] - it["l"]); r = max(0, it["r"] - it["cr"])
    return "clip-path:inset(%.1fpx %.1fpx %.1fpx %.1fpx);" % (t, r, b, l) if (t or b or l or r) else ""


def icon_url(tex):
    name = None
    num = re.search(r"\d{6,}", tex or "")
    if num: name = ICONS.get(int(num.group(0)) - 130000)
    elif "Note" in tex: name = ICONS["note"]
    elif "MeleeDamage" in tex: name = ICONS["melee"]
    elif "QuestionMark" in tex: name = ICONS["question"]
    return "https://wow.zamimg.com/images/wow/icons/medium/%s.jpg" % name if name else None


ORDER = {"box": 0, "EditBox": 0, "color": 1, "tex": 2, "text": 3}


def fragment(v, ground="#090909", edge="1px solid #000"):
    """the window as absolutely placed boxes, in its own pixels"""
    parts = []
    for it in sorted(v["items"], key=lambda x: (x["d"] + (0.5 if x["k"] in ("color", "tex", "text") else 0), ORDER[x["k"]])):
        l, t, w, h = it["l"], it["t"], it["r"] - it["l"], it["b"] - it["t"]
        base = "position:absolute;left:%.1fpx;top:%.1fpx;width:%.1fpx;height:%.1fpx;%s%s" % (
            l, t, max(w, 0), max(h, 0), clip(it), ("opacity:%.2f;" % it["a"]) if it.get("a", 1) < 1 else "")
        k, txt = it["k"], it["text"]
        if k in ("box", "EditBox"):
            inner = ""
            if k == "EditBox":
                inner = '<div style="color:#f5f5f5;font-size:12px;line-height:%dpx;padding:0 5px;white-space:pre;overflow:hidden">%s</div>' % (18 if h < 30 else 15, rich(txt))
            parts.append('<div style="%sbackground:%s;border:1px solid %s;box-sizing:border-box;overflow:hidden">%s</div>' % (
                base, css(it["bd"]) if it["bd"] else "transparent", css(it["edge"]) if it["edge"] else "#000", inner))
        elif k == "color":
            parts.append('<div style="%sbackground:%s"></div>' % (base, css(it["col"])))
        elif k == "tex":
            tex = it["tex"]
            m = re.search(r"RaidTargetingIcon_(\d)", tex)
            url = icon_url(tex)
            if "ExpandArrow" in tex: parts.append('<div style="%scolor:#949494;font-size:8px;line-height:%dpx;text-align:center">&#9662;</div>' % (base, h))
            elif "OptionsButton" in tex: parts.append('<div style="%scolor:#9a9a9a;font-size:14px;line-height:%dpx;text-align:center">&#9881;</div>' % (base, h))
            elif "Skull" in tex: parts.append('<div style="%scolor:#e05c54;font-size:13px;line-height:%dpx;text-align:center">&#9760;</div>' % (base, h))
            elif "SizeGrabber" in tex: parts.append('<div style="%scolor:#555;font-size:11px;line-height:%dpx">&#9698;</div>' % (base, h))
            elif m: parts.append('<div style="%s%s"></div>' % (base, MARK[int(m.group(1))]))
            elif "logo" in tex: parts.append('<img src="LOGO" alt="" style="%sborder-radius:50%%">' % base)
            elif url: parts.append('<img src="%s" alt="" style="%sobject-fit:cover">' % (url, base))
            else: parts.append('<div style="%sbackground:linear-gradient(135deg,#6a4a9a,#2a1a40)"></div>' % base)
        else:
            size = it["size"]
            multi = h > size * 1.9
            parts.append('<div style="%scolor:%s;font-size:%dpx;line-height:%dpx;text-align:%s;%s">%s</div>' % (
                base, css(it["col"]) if it["col"] else "#dbdbdb", size, size + 2, (it["j"] or "left").lower(),
                "overflow:hidden;" if multi else "white-space:nowrap;overflow:hidden;", rich(txt)))
    return ('<div style="position:relative;width:%dpx;height:%dpx;background:%s;border:%s;overflow:hidden;'
            "font-family:'Arial Narrow','Helvetica Neue Condensed','Roboto Condensed',Arial,sans-serif;font-stretch:condensed\">\n%s\n</div>") % (v["w"], v["h"], ground, edge, "\n".join(parts))


def views():
    src = open(os.path.join(HERE, "harness.lua")).read()
    end = 'print(("%d checks, %d failed"):format(checks, failures))'
    assert src.count(end) == 1
    tmp = tempfile.mkdtemp(prefix="cutecombat-pics-")
    out = os.path.join(tmp, "views.json")
    lua = os.path.join(HERE, ".harness_pics.lua")
    open(lua, "w").write(src.replace(end, "local PICS_OUT = %r\n" % out + SCENARIO + end))
    try:
        r = subprocess.run(["luajit", lua], capture_output=True, text=True, timeout=300, cwd=HERE)
    finally:
        os.remove(lua)
    if not os.path.exists(out):
        sys.exit("the harness made no views:\n" + (r.stdout + r.stderr)[-3000:])
    return json.load(open(out))


def main():
    page = "--page" in sys.argv
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    outdir = os.path.abspath(args[0]) if args else tempfile.mkdtemp(prefix="cutecombat-pics-")
    os.makedirs(outdir, exist_ok=True)
    logo = "file://" + os.path.join(HERE, "CuteCombat", "art", "logo.png")
    every = views()
    # the two overlays as one picture, the casts over what comes next, on a stand-in for the game's scene
    over = [v for v in every if v["title"].startswith("overlay-")]
    if len(over) == 2:
        casts = next(v for v in over if v["title"] == "overlay-casts")
        nxt = next(v for v in over if v["title"] == "overlay-next")
        w, h = max(casts["w"], nxt["w"]) + 48, casts["h"] + nxt["h"] + 60
        doc = ('<!doctype html><meta charset="utf-8"><body style="margin:0;background:#3b4a36">'
               '<div style="padding:20px 24px">%s<div style="height:14px"></div>%s</div></body>') % (
                   fragment(casts, "transparent", "0"), fragment(nxt, "transparent", "0"))
        hp = os.path.join(outdir, "overlay.html")
        open(hp, "w").write(doc)
        png = os.path.join(outdir, "overlay.png")
        subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--no-first-run", "--force-device-scale-factor=2",
                        "--window-size=%d,%d" % (w, h), "--virtual-time-budget=6000", "--screenshot=" + png, "file://" + hp], capture_output=True, timeout=120)
        print(png if os.path.exists(png) else "no picture: overlay")
        if page:
            # the page's picture: the two overlays as the addon lays them out, the casts over what comes next
            mock = os.path.join(HERE, "mock.html")
            s = open(mock).read()
            a, b = "<!--@overlays-->", "<!--/@overlays-->"
            assert s.count(a) == 1 and s.count(b) == 1, "mock.html has no @overlays markers"
            top = 92
            both = ('<div style="position:absolute;left:40px;top:%dpx">%s</div>\n<div style="position:absolute;left:40px;top:%dpx">%s</div>\n'
                    '<div class="cap" style="top:%dpx">The fight so far, each cast and debuff at its time; under it, what comes next on your timeline.</div>') % (
                        top, fragment(casts, "transparent", "0"), top + casts["h"] + 10, fragment(nxt, "transparent", "0"), top + casts["h"] + nxt["h"] + 20)
            s = s[:s.index(a) + len(a)] + "\n" + both + "\n" + s[s.index(b):]
            open(mock, "w").write(s)
            print("mock.html: the overlays written")
    for v in [v for v in every if not v["title"].startswith("overlay-")]:
        frag = fragment(v)
        doc = '<!doctype html><meta charset="utf-8"><body style="margin:0;background:#2f3a2c"><div style="margin:16px;box-shadow:0 0 0 4px rgba(0,0,0,.45);width:%dpx">%s</div></body>' % (
            v["w"] + 2, frag.replace('src="LOGO"', 'src="%s"' % logo))
        h = os.path.join(outdir, v["title"] + ".html")
        open(h, "w").write(doc)
        png = os.path.join(outdir, v["title"] + ".png")
        subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--no-first-run", "--window-size=%d,%d" % (v["w"] + 34, v["h"] + 34),
                        "--virtual-time-budget=6000", "--screenshot=" + png, "file://" + h], capture_output=True, timeout=120)
        print(png if os.path.exists(png) else "no picture: " + v["title"])
        if page and v["title"] == "list":
            mock = os.path.join(HERE, "mock.html")
            s = open(mock).read()
            a, b = "<!--@window-->", "<!--/@window-->"
            assert s.count(a) == 1 and s.count(b) == 1, "mock.html has no @window markers"
            s = s[:s.index(a) + len(a)] + "\n" + frag.replace('src="LOGO"', 'src="CuteCombat/art/logo.png"') + "\n" + s[s.index(b):]
            open(mock, "w").write(s)
            print("mock.html: the window written")


if __name__ == "__main__":
    main()
