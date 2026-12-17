-- Container: the "target" and "player" sources on Blizzard's aura container (Blizzard_AuraContainer, CustomAuraContainerTemplate).
-- Owner: Tracker (Sources/). Load: core, after Sources\Container\Apply.lua (which follows Render\Ants.xml).
-- Must not: set up or restyle a group in combat (it waits for the end), read an aura button's values while auras are secret.
-- This file holds the overlays (aura slots over our own bars and icons), the swap gates and the pre-create of the login.
-- The rest of the old file lives in Sources/Container/ (T-594 plan, steps 1 and 2): Base.lua (K, state, kind groups,
-- boxes), Effects.lua (the pandemic and glow effects), Buttons.lua (the bar look in each button, group options,
-- Configure), Rows.lua (the shared row), Stage.lua (staged adds, NS.LoadLater), Apply.lua (K.Apply, K.StyleAll, K.Place,
-- K.Refresh and the event frame). They share one table, K.Shared (Sh here), and this file takes the names it uses from it.
-- 12.2 hides auras from addon code in combat, but the game's aura container
-- may match them by spell ID itself (your debuffs on an enemy, buffs on a
-- friend) and drive the display widgets an addon hands it. So:
--   * one container per group and unit (target: HARMFUL, player: HELPFUL)
--   * one aura group per bar, at most one frame, matching the bar's spell IDs
--   * our bar look is built inside each aura button the game creates, and the
--     button drives it: duration bar, duration text, icon, name, stack count
--   * the container's flow layout packs the visible bars, so a missing aura
--     leaves no gap, with no addon code involved.
-- Aura buttons refuse addon access while auras are secret, so groups are set
-- up and restyled out of combat; a change made in combat waits for its end.
local ADDON, NS = ...

local K = NS.Containers
-- Sh, not S: many functions below have a local S = K.stage (the staged add queue)
local Sh = K.Shared

local ColdNote, dps, heapKB = Sh.ColdNote, Sh.dps, Sh.heapKB
local SetBoxShown, Refetch, SlotsIn = Sh.SetBoxShown, Sh.Refetch, Sh.SlotsIn
local GroupSize, NewEffect, WHITE = Sh.GroupSize, Sh.NewEffect, Sh.WHITE
local Build, BindTime, StylePandemic = Sh.Build, Sh.BindTime, Sh.StylePandemic
local EnsureRowFrames = Sh.EnsureRowFrames

----------------------------------------------------------------------------
-- Overlays: an aura shown on top of one of our own bars or icons, through an
-- aura slot (AddAuraSlot: one aura, anchored by hand) of a container of its
-- own. Addon code can't read auras in combat, but the game fills the slot's
-- widgets itself. Three kinds:
--   stacks : just the aura's stack count (Demonic Core on Demonbolt...)
--   full   : the whole aura (icon, timer, stacks, pandemic) over a greyed
--            copy we draw ourselves: "show while missing"
--   glow   : a glow, shown while the aura is up (a proc on a cooldown...)
-- Slots can't be removed: spare ones are disabled and reused.
----------------------------------------------------------------------------

K.ovl = {}                 -- unit -> { frame, made = {kind=n}, frames = {kind={...}}, parts = {key=p}, entries = {kind={...}} }
K.ovlPending = false
K.OVL_FILTER = { player = "HELPFUL", target = "HARMFUL" }
K.KINDS = { "stacks", "full", "glow", "pip", "buffswipe", "powertint", "salvo" }
-- Blizzard's pale gold for an item's aura (ITEM_AURA_COLOR), the buff-up swipe and border
K.BUFF_SWIPE_COLOR = { 1, 0.95, 0.57, 0.7 }
K.BUFF_BORDER_COLOR = { 1, 0.95, 0.57, 1 }

local function OverlayBox(unit)
    local box = K.ovl[unit]
    if box then return box end
    local t0, kb0 = dps(), heapKB("count")      -- (T-490 S0.3)
    local ok, f = pcall(CreateFrame, "AuraContainer", "MyAuraBars_Overlay_" .. unit, UIParent,
        "CustomAuraContainerTemplate")
    ColdNote("overlay", "create", t0, kb0)
    if not ok or not f or type(f.AddAuraSlot) ~= "function" then return nil end
    f:SetUnit(unit)
    if K.perfOff and not InCombatLockdown() then f:Hide() end   -- (T-422)
    f:SetSize(1, 1)
    f:SetPoint("CENTER")
    box = { frame = f, unit = unit, made = {}, frames = {}, parts = {}, entries = {} }
    for _, k in ipairs(K.KINDS) do
        box.made[k], box.frames[k], box.entries[k] = 0, {}, {}
    end
    K.ovl[unit] = box
    return box
end

local function OverlayKey(kind, unit, i) return "mab_ovl_" .. kind .. "_" .. unit .. "_" .. i end

local function Filters(e)
    local ids = {}
    for _, id in ipairs(e.ids) do ids[id] = true end
    local f = { includeSpellIDs = ids }
    if e.mine ~= false then f.isFromPlayerOrPlayerPet = true end
    return f
end

local function FilterString(e)
    local f = K.OVL_FILTER[e.unit]
    if e.mine ~= false then f = f .. "|PLAYER" end
    return f
end

-- slot widgets per kind (run once per slot, before the game locks it);
-- each also takes its first styling there, since afterwards a key or an
-- encounter may keep the slot locked for a long while
local STYLE = {}
local function FirstStyle(kind, button, box, key, e)
    local p = box.parts[key]
    if p and e then
        local ok, err = pcall(STYLE[kind], button, p, e, true)
        if not ok then
            -- (T-494) a first style that did not finish leaves the slot with the template's own size and layout until
            -- the next restyle. Whatever the reason (a refusal while the buttons are locked, in or out of combat), the
            -- overlay restyle is asked for: RunPending (combat end, the restriction events, the 10 s ticker) runs
            -- K.StyleOverlays, which sets the slot up again. Only a refusal stays quiet.
            K.ovlStyle = true
            if not K.Refused(err) then geterrorhandler()(err) end
        end
    end
end
local INIT = {}
function INIT.stacks(button, box, key, e)
    local p = { key = key }
    p.text = CreateFrame("Frame", nil, button)
    p.text:SetAllPoints()
    p.stk = p.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    if button.EnableMouse then button:EnableMouse(false) end
    button:SetApplicationCount(p.stk)
    box.parts[key] = p
    FirstStyle("stacks", button, box, key, e)
end
function INIT.full(button, box, key, e)
    -- the bars' own builder: everything a container bar has, pandemic included
    K.cfgOf[key] = e.cfg
    Build(button, key, e.bar.gid)
    box.parts[key] = K.parts[button]
    FirstStyle("full", button, box, key, e)
end
function INIT.glow(button, box, key, e)
    local p = { key = key }
    if button.EnableMouse then button:EnableMouse(false) end
    p.effect = NewEffect(button)
    -- the sparkle's animations join later, once that look is first used
    p.effect.register = function(ag)
        ag:Play()
        button:AddAuraShownAnimation(ag)
    end
    for _, ag in ipairs(p.effect.anims) do
        ag:Play()
        -- restarted each time the aura appears
        pcall(button.AddAuraShownAnimation, button, ag)
    end
    box.parts[key] = p
    FirstStyle("glow", button, box, key, e)
end

function K.IsSecret(v) return issecretvalue ~= nil and issecretvalue(v) end

-- Our icon texture -> the slot's picture of it. One hook per icon texture; the target is
-- swapped in the table (a bar object is reused for another bar: the newest slot wins).
-- The texture value is only handed on, so a secret one is fine; a refused call (the slot
-- locked in combat) is dropped, and the next out-of-combat restyle copies it again.
K.iconMirror = setmetatable({}, { __mode = "k" })
local iconHooked = setmetatable({}, { __mode = "k" })
K.mirrorOf = setmetatable({}, { __mode = "k" })     -- slot picture -> the icon it follows
-- one source per slot picture: a slot that now follows another icon lets the old one go
function K.UnmirrorIcon(dst)
    local old = K.mirrorOf[dst]
    if old and K.iconMirror[old] == dst then K.iconMirror[old] = nil end
    K.mirrorOf[dst] = nil
end
function K.MirrorIcon(src, dst)
    if K.mirrorOf[dst] ~= src then K.UnmirrorIcon(dst) end
    K.mirrorOf[dst] = src
    K.iconMirror[src] = dst
    if iconHooked[src] then return end
    local ok = pcall(hooksecurefunc, src, "SetTexture", function(self, tex) K.OnIconTexture(self, tex) end)
    if ok then iconHooked[src] = true end
end
-- the SetTexture hook's body (T-409: a table entry, so the Probe can time it); tex is only handed on
function K.OnIconTexture(self, tex)
    local m = K.iconMirror[self]
    if m then pcall(m.SetTexture, m, tex) end
end

-- The buff-up swipe of a cooldown icon (T-178): while the spell's buff is on you,
-- a pale gold swipe runs over the icon above our own cooldown swipe, with a gold
-- border and the icon in full colour. All of it is children of the slot's button:
-- the game shows and hides the button with the aura and drives the Cooldown from
-- the aura's duration (SetDurationCooldown), so no aura is read and presence is
-- never tested in Lua.
function INIT.buffswipe(button, box, key, e)
    local p = { key = key, f = button, gid = e.bar.gid }
    if button.EnableMouse then button:EnableMouse(false) end
    p.icon = button:CreateTexture(nil, "ARTWORK")
    p.icon:SetAllPoints()
    p.cd = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
    p.cd:SetAllPoints()
    p.cd:SetDrawEdge(false)
    p.cd:SetDrawBling(false)
    p.cd:SetHideCountdownNumbers(true)
    p.border = NS.Outline(button)
    p.border:SetAllPoints()
    p.border:SetFrameLevel(button:GetFrameLevel() + 3)
    button:SetDurationCooldown(p.cd)
    -- the aura's own remaining time as text, formatted by the game from the aura's
    -- duration (our rule formatter, as on every container bar): nothing is read in Lua
    p.text = CreateFrame("Frame", nil, button)
    p.text:SetAllPoints()
    p.text:SetFrameLevel(button:GetFrameLevel() + 4)
    p.time = p.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    p.time:SetJustifyH("RIGHT")
    BindTime(button, p, NS.StyleOf(e.bar.gid).timeFormat or "dec1")
    box.parts[key] = p
    FirstStyle("buffswipe", button, box, key, e)
end

-- One segment of a resource bar (a buff's stacks shown as segments). Each
-- segment is its own slot on the same aura: the game fills its bar from the
-- aura's stack count through an applications window (min i - 1, max i), so a
-- segment is full from i stacks, empty below; the count never reaches Lua.
-- A one-segment bar (an aura that doesn't stack) is a texture, shown with
-- the button, i.e. while the aura is up. The slot also carries the stack
-- count text and, for "only while up" groups, the segment's own frame.
function INIT.pip(button, box, key, e)
    local p = { key = key }
    if button.EnableMouse then button:EnableMouse(false) end
    p.border = NS.Outline(button)
    p.border:SetAllPoints()
    p.border:SetTexture(WHITE)
    p.bg = button:CreateTexture(nil, "BACKGROUND", nil, -6)
    p.sb = CreateFrame("StatusBar", nil, button)
    p.full = p.sb:CreateTexture(nil, "ARTWORK")
    p.full:SetAllPoints()
    p.text = CreateFrame("Frame", nil, button)
    p.text:SetAllPoints()
    p.stk = p.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    button:SetApplicationCount(p.stk)
    box.parts[key] = p
    FirstStyle("pip", button, box, key, e)
end

-- where the overlay sits: over the icon (or the whole bar)
local function Over(o, s)
    if s.display == "icons" then return o.icon end
    return (s.showIcon and o.icon) or o.fill
end

-- the count over the icon, big in the middle for a "big stack number" icon
function STYLE.stacks(button, p, e)
    local o = e.bar
    local s = NS.StyleOf(o.gid)
    button:ClearAllPoints()
    button:SetAllPoints(Over(o, s))
    button:SetFrameStrata(o.f:GetFrameStrata())
    button:SetFrameLevel(o.f:GetFrameLevel() + 10)
    local big = s.display == "icons" and o.cfg.bigStacks
    local size = big and ((s.bigStackSize and s.bigStackSize > 0) and s.bigStackSize or math.floor(math.min(NS.IconDims(s)) * 0.5 + 0.5))
        or (s.display == "icons" and select(2, NS.IconTextSizes(s, o.gid))) or NS.StackSize(s)   -- (T-155: kept clear of the time)
    local path = NS.Media.Fetch("font", s.font)
    local outline = s.outline ~= "" and s.outline or nil
    if not p.stk:SetFont(path, size, outline) then p.stk:SetFont(STANDARD_TEXT_FONT, size, outline) end
    p.stk:ClearAllPoints()
    if big then
        p.stk:SetPoint("CENTER", p.text, "CENTER", 0, 1)
    else
        -- the overlay already sits over the icon (or bar): the stacks spot there. Above the
        -- icon (T-153): on the outer frame, so the count is exactly where Bars.lua puts it
        local e2, above = NS.db.textLayout.bars.stacks, false
        if s.display == "icons" then e2, above = NS.StackEntry(o.gid) end    -- (not an aura group: the corner inside)
        NS.Display.PlaceText(p.stk, above and o.f or p.text, e2)
    end
end
-- the live aura exactly over our greyed copy
function STYLE.full(button, p, e, force)
    local o = e.bar
    p.gid = o.gid
    K.cfgOf[p.key] = e.cfg
    -- laid over one of our own bars (its geometry is not in the signature):
    -- always styled in full
    p.overlay = true
    K.StyleButton(button, p, force)
    button:ClearAllPoints()
    button:SetAllPoints(o.f)
    button:SetFrameStrata(o.f:GetFrameStrata())
    button:SetFrameLevel(o.f:GetFrameLevel() + 6)
end
function STYLE.glow(button, p, e)
    local o = e.bar
    local s = NS.StyleOf(o.gid)
    local region = s.display == "icons" and o.icon or o.f
    button:ClearAllPoints()
    button:SetAllPoints(region)
    button:SetFrameStrata(o.f:GetFrameStrata())
    button:SetFrameLevel(o.f:GetFrameLevel() + 12)
    local w, h = GroupSize(o.gid)
    K.ApplyLook(p.effect, "glow", w, h, nil, e.cfg)
    -- runs re-measured: restart them (out of combat, the only time we style)
    for _, ag in ipairs(p.effect.anims) do pcall(ag.Restart, ag) end
end

-- laid over the cooldown icon, above our own swipe (+1) and below its text (+3)
function STYLE.buffswipe(button, p, e)
    local o = e.bar
    local s = NS.StyleOf(o.gid)
    local region = (s.display == "icons" and o.icon) or (s.showIcon and o.icon) or nil
    if not region then
        -- no icon to cover: an effect already made while this was an icon group goes dark
        -- (alpha only, never built here); the saved setting stays for a switch back
        if p.panReady then StylePandemic(p, e.cfg, false) end
        return
    end
    button:ClearAllPoints()
    button:SetAllPoints(region)
    button:SetFrameStrata(o.f:GetFrameStrata())
    -- above our icon's own text (its frame is at +3: Bars.lua), so our cooldown time is
    -- covered while the aura is up; below the stack / glow overlays (+10 / +12). The
    -- icon copy also covers our own charge or stack count meanwhile (accepted)
    button:SetFrameLevel(o.f:GetFrameLevel() + 5)
    -- the icon in full colour: our icon's own picture (a plain texture of ours), never grey
    -- (T-194) A frozen copy went stale when the spell's picture changed (Wither for Corruption):
    -- the picture is copied now (a secret texture is handed on, never compared or skipped), and
    -- the slot follows every later SetTexture of our icon, in combat too.
    local okT, tex = pcall(o.icon.GetTexture, o.icon)
    if okT and (K.IsSecret(tex) or tex ~= nil) then pcall(p.icon.SetTexture, p.icon, tex) end
    local okC, a, b, c, d, e2, f2, g, h = pcall(o.icon.GetTexCoord, o.icon)
    if okC and a and not K.IsSecret(a) then p.icon:SetTexCoord(a, b, c, d, e2, f2, g, h) end
    K.MirrorIcon(o.icon, p.icon)
    p.icon:SetDesaturated(false)
    p.icon:SetVertexColor(1, 1, 1, 1)
    -- Blizzard's own Cooldown Manager buff swipe: the aura's duration, not reversed
    p.cd:SetSwipeColor(unpack(K.BUFF_SWIPE_COLOR))
    p.cd:SetDrawSwipe(true)
    p.cd:SetDrawEdge(false)
    pcall(p.cd.SetReverse, p.cd, false)
    -- A target debuff keeps the icon's normal border: the slot covers only the icon's inner
    -- area (region = o.icon, inset by the border, Bars.lua StyleIcon :503), so our own border
    -- stays visible around it, whatever its colour, size (0 = none) or snapping. The gold
    -- border is for player buffs only.
    if e.unit == "target" then
        p.border:Hide()
    else
        p.border:Show()
        p.border:SetThickness(1)
        p.border:SetVertexColor(unpack(K.BUFF_BORDER_COLOR))
    end
    -- the time text, in the group's own icon time style (Bars.lua StyleIcon): font, size,
    -- outline and the text layout's time place. Faded, not hidden (the game drives the text).
    local fmt = s.timeFormat or "dec1"
    if p.timeFmt ~= fmt then BindTime(button, p, fmt) end
    local bs = e.cfg and e.cfg.buffSwipe
    local show = s.iconTimeText ~= false and not (type(bs) == "table" and bs.showTime == false)
    p.time:SetAlpha(show and 1 or 0)
    local iw, ih = NS.IconDims(s)
    local size
    if e.cfg and e.cfg.bigStacks then
        size = math.max(8, math.floor(NS.FontSize(s, "icons") * 0.85 + 0.5))
        p.time:ClearAllPoints()
        p.time:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT", -1, 2)
        p.time:SetJustifyH("RIGHT")
    else
        size = NS.IconTextSizes(s, o.gid, ih)
    end
    local path = NS.Media.Fetch("font", s.font)
    local outline = s.outline ~= "" and s.outline or nil
    if not p.time:SetFont(path, size, outline) then
        if not p.time:SetFont(STANDARD_TEXT_FONT, size, outline) then p.time:SetFontObject("GameFontHighlightSmall") end
    end
    if not (e.cfg and e.cfg.bigStacks) then
        local TL = NS.db and NS.db.textLayout and NS.db.textLayout.icons
        if TL and TL.time then NS.Display.PlaceText(p.time, region, TL.time) end
    end
    -- the refresh-window effect (cfg.buffSwipe.pandemic == true), made and registered with the
    -- button only out of combat; an effect nobody asks for is never made. Above the swipe, border
    -- and time text (p.text is at +4, the effect one more), as on our container bars.
    -- (icon groups only: a bar's own aura pandemic is a different thing and is not touched)
    p.gid = o.gid
    StylePandemic(p, e.cfg, s.display == "icons" and type(bs) == "table" and bs.pandemic == true)
end

-- One buff colour of a resource bar (T-203). The slot's button sits over the bar and holds our
-- own StatusBar(s), one per fill (the power fill, the one bar, or a segment): the game shows the
-- button only while the buff is up, Resources.lua feeds the bars the base fill's own values
-- (secret values go straight to the bars). Set up out of combat only.
function INIT.powertint(button, box, key, e)
    local p = { key = key, bars = {} }
    if button.EnableMouse then button:EnableMouse(false) end
    box.parts[key] = p
    FirstStyle("powertint", button, box, key, e)
end

-- T-299: the fill texture of a resource overlay: its bar's own texture (Resources.lua R.TextureOf,
-- e.key = "power" | "mana" | "classpt" | "salvo"), else the shared one. A plain name, set on restyle.
local function ResTexture(e)
    local R = NS.Resources
    local name = R and R.TextureOf and R.TextureOf(e.key)
    return name or NS.db.resources.texture
end

function STYLE.powertint(button, p, e)
    local fills = e.fills
    if type(fills) ~= "table" or not fills[1] or not e.anchor then return end
    button:ClearAllPoints()
    button:SetAllPoints(e.anchor)
    button:SetFrameStrata(fills[1]:GetFrameStrata())
    -- base fill +0, the first buff on top: +10 + (count - priority); the lines are at +30.
    -- Per-point buff rules (e.levelBase 20) sit above the whole-bar buff colours.
    button:SetFrameLevel(fills[1]:GetFrameLevel() + (e.levelBase or 10) + math.max(0, (e.count or 1) - (e.prio or 1)))
    local tex = NS.Media.Fetch("statusbar", ResTexture(e))
    local c = e.color or { 1, 1, 1, 1 }
    for i, fill in ipairs(fills) do
        local sb = p.bars[i]
        if not sb then
            sb = CreateFrame("StatusBar", nil, button)
            p.bars[i] = sb
        end
        sb:ClearAllPoints()
        sb:SetAllPoints(fill)
        sb:SetStatusBarTexture(tex)
        -- a bar whose colour comes from a curve (Resources.lua feeds it each update) starts clear
        if e.curves and e.curves[i] then
            sb:SetStatusBarColor(c[1], c[2], c[3], 0)
        else
            sb:SetStatusBarColor(c[1], c[2], c[3], c[4] or 1)
        end
        sb:SetMinMaxValues(0, 1)
        sb:SetValue(0)
        -- faded with the bar it tints (e.shown: set by Resources.lua; the slot itself is
        -- shown by the game with the buff, whatever the bar does)
        sb:SetAlpha(e.shown == false and 0 or 1)
        sb:Show()
    end
    for i = #fills + 1, #p.bars do p.bars[i]:Hide() end
    -- one slot, one bar entry: a slot given to another entry lets the old one go
    if p.entry and p.entry ~= e and p.entry.tint == p then p.entry.tint = nil end
    p.entry = e
    e.tint = p
end

-- The Arcane Salvo bar (T-252): ONE slot for the aura (unit "player", HELPFUL, its spell ID),
-- shown by the game while the buff is up. In it, our own smooth StatusBar over the bar's fill,
-- handed to button:SetApplicationBar with the window 0 .. max (the game fills it C-side: the
-- count may be secret and never reaches Lua), and the count text through
-- SetApplicationCount. "x / max" is two texts side by side: the secret count, and a plain
-- " / max" of ours (the cached plain maximum). Entries come from Resources.lua (e.max, e.ease,
-- e.text, e.textPos, e.tdx, e.tdy, e.color, anchor, fills). Set up out of combat only.
function INIT.salvo(button, box, key, e)
    local p = { key = key, bars = {} }
    if button.EnableMouse then button:EnableMouse(false) end
    p.sb = CreateFrame("StatusBar", nil, button)
    p.bars[1] = p.sb
    p.text = CreateFrame("Frame", nil, button)
    p.text:SetAllPoints()
    p.stk = p.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    p.sep = p.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    button:SetApplicationCount(p.stk)
    box.parts[key] = p
    FirstStyle("salvo", button, box, key, e)
end

function STYLE.salvo(button, p, e)
    local fills = e.fills
    local ref = type(fills) == "table" and fills[1]
    if not (ref and e.anchor) then return end
    button:ClearAllPoints()
    button:SetAllPoints(e.anchor)
    button:SetFrameStrata(ref:GetFrameStrata())
    button:SetFrameLevel(ref:GetFrameLevel() + 10)
    p.sb:SetFrameLevel(button:GetFrameLevel() + 1)
    p.text:SetFrameLevel(button:GetFrameLevel() + 3)
    p.sb:ClearAllPoints()
    p.sb:SetAllPoints(ref)
    p.sb:SetStatusBarTexture(NS.Media.Fetch("statusbar", ResTexture(e)))
    local c = e.color or { 1, 1, 1, 1 }
    p.sb:SetStatusBarColor(c[1], c[2], c[3], c[4] or 1)
    p.sb:SetAlpha(e.shown == false and 0 or 1)
    p.sb:Show()
    -- the window 0 .. max, eased when the resources are smooth; set again only when it changed
    local I = Enum.StatusBarInterpolation
    local ease = e.ease and I and I.ExponentialEaseOut or nil
    local win = tostring(e.max) .. (ease and "e" or "")
    if p.win ~= win then
        local ok, err = pcall(button.SetApplicationBar, button, p.sb,
            { minApplications = 0, maxApplications = e.max, interpolation = ease })
        if ok then p.win = win elseif not K.Refused(err) then geterrorhandler()(err) else error(err) end
    end
    -- the count text: font like the other resource texts; "full" adds our plain " / max"
    local R = NS.db.resources
    local path = NS.Media.Fetch("font", R.font)
    local outline = R.outline ~= "" and R.outline or nil
    local size = R.fontSize or 12
    for _, fs in ipairs({ p.stk, p.sep }) do
        if not fs:SetFont(path, size, outline) then fs:SetFont(STANDARD_TEXT_FONT, size, outline) end
        fs:ClearAllPoints()
        fs:SetAlpha(e.shown == false and 0 or 1)
    end
    local mode, pos = e.text, e.textPos or "CENTER"
    local dx, dy = e.tdx or 0, e.tdy or 0
    if mode == "none" then
        p.stk:SetAlpha(0)
        p.sep:SetAlpha(0)
        p.sep:SetText("")
    elseif mode == "value" then
        p.sep:SetText("")
        local pt = (pos == "LEFT" or pos == "RIGHT") and pos or "CENTER"
        p.stk:SetPoint(pt, ref, pt, (pt == "LEFT" and 4 or (pt == "RIGHT" and -4 or 0)) + dx, dy)
        p.stk:SetJustifyH(pt)
    else
        -- "full": the count ends where " / max" starts
        p.sep:SetText(" / " .. tostring(e.max))
        p.sep:SetJustifyH("LEFT")
        p.stk:SetJustifyH("RIGHT")
        if pos == "LEFT" then
            p.stk:SetPoint("LEFT", ref, "LEFT", 4 + dx, dy)
            p.sep:SetPoint("LEFT", p.stk, "RIGHT", 0, 0)
        elseif pos == "RIGHT" then
            p.sep:SetPoint("RIGHT", ref, "RIGHT", -4 + dx, dy)
            p.stk:SetPoint("RIGHT", p.sep, "LEFT", 0, 0)
        else
            p.sep:SetPoint("CENTER", ref, "CENTER", dx, dy)
            p.stk:SetPoint("RIGHT", p.sep, "LEFT", 0, 0)
        end
    end
    -- one slot, one bar entry: a slot given to another entry lets the old one go
    if p.entry and p.entry ~= e and p.entry.tint == p then p.entry.tint = nil end
    p.entry = e
    e.tint = p
end

function STYLE.pip(button, p, e)
    local o = e.bar
    local s = NS.StyleOf(o.gid)
    local pip = o.pips and o.pips[e.pip]
    if not pip then return end
    button:ClearAllPoints()
    button:SetAllPoints(pip)
    button:SetFrameStrata(o.f:GetFrameStrata())
    button:SetFrameLevel(o.f:GetFrameLevel() + 6)
    -- the bar's pixel layout (Bars.lua): fill inset, and (shared border) the
    -- border reaching out over the shared dividers, so lines stay one wide
    local b, out = o.pipInset or 0, o.pipOutset or 0
    -- the segment's frame rides on the button only for "only while up" groups
    local own = s.resHideMissing == true
    p.border:ClearAllPoints()
    p.border:SetPoint("TOPLEFT", -out, out)
    p.border:SetPoint("BOTTOMRIGHT", out, -out)
    p.border:SetThickness(out > 0 and out or b)
    p.border:SetShown(own and (b > 0 or out > 0))
    p.border:SetVertexColor(unpack(s.borderColor))
    p.bg:ClearAllPoints()
    p.bg:SetPoint("TOPLEFT", b, -b)
    p.bg:SetPoint("BOTTOMRIGHT", -b, b)
    p.bg:SetTexture(NS.Media.Fetch("statusbar", s.bgTexture))
    p.bg:SetVertexColor(unpack(s.bgColor))
    p.bg:SetShown(own)
    p.sb:ClearAllPoints()
    p.sb:SetPoint("TOPLEFT", b, -b)
    p.sb:SetPoint("BOTTOMRIGHT", -b, b)
    local tex = NS.Media.Fetch("statusbar", s.texture)
    local r, g, bl, a = NS.Display.ResourceColor(o.cfg, s, e.pip, e.n)
    p.sb:SetStatusBarTexture(tex)
    p.sb:SetStatusBarColor(r, g, bl, a)
    p.full:SetTexture(tex)
    p.full:SetVertexColor(r, g, bl, a)
    local presence = e.n <= 1
    p.full:SetShown(presence)
    p.sb:GetStatusBarTexture():SetAlpha(presence and 0 or 1)
    -- the game moves the fill itself; eased when the group asks (resSmooth, on by default)
    local I = Enum.StatusBarInterpolation
    local ease = s.resSmooth ~= false and I and I.ExponentialEaseOut or nil
    local win = (presence and 0 or e.pip) .. (ease and "e" or "")
    if p.win ~= win then
        local ok, err = pcall(button.SetApplicationBar, button, p.sb,
            { minApplications = presence and 0 or e.pip - 1, maxApplications = presence and 1 or e.pip,
              interpolation = ease })
        if ok then p.win = win elseif not K.Refused(err) then geterrorhandler()(err) else error(err) end
    end
    -- the count, once per bar: on the first segment, placed over the whole bar
    local count = e.pip == 1 and s.resShowCount ~= false
    p.stk:SetAlpha(count and 1 or 0)
    if count then
        local path = NS.Media.Fetch("font", s.font)
        local outline = s.outline ~= "" and s.outline or nil
        local size = NS.StackSize(s, "bars")
        if not p.stk:SetFont(path, size, outline) then p.stk:SetFont(STANDARD_TEXT_FONT, size, outline) end
        p.stk:ClearAllPoints()
        local cp = s.resCountPos or "RIGHT"
        if cp == "OUTRIGHT" then
            p.stk:SetPoint("LEFT", o.f, "RIGHT", 4, 0)
        elseif cp == "CENTER" then
            p.stk:SetPoint("CENTER", o.f, "CENTER", 0, 0)
        else
            p.stk:SetPoint("RIGHT", o.f, "RIGHT", -4, 0)
        end
    end
end

-- One slot of a box: made the first time, filter and look set again after. (T-506) The first time (a cold
-- AddAuraSlot, 1.5 ms or more inside Blizzard) is queued with the group adds (K.QueueSlot) unless `now`: ADDON_LOADED,
-- combat, a gate. Nothing reads a slot that is not there yet: StyleOverlays, Describe and the tint feed skip a missing
-- button / part (e.tint stays nil), and the add styles the slot itself (STYLE below / FirstStyle).
local function ApplySlot(box, kind, i, e, now)
    if not now and i > box.made[kind] and not box.gate and K.QueueSlot(box, kind, i) then return end
    local f = box.frame
    local key = OverlayKey(kind, box.unit, i)
    local ok, err = pcall(function()
        local t0, kb0 = dps(), heapKB("count")      -- (T-490 S0.3)
        local ck = box.gate and "gate" or "overlay"
        if i > box.made[kind] then
            if kind == "full" then K.cfgOf[key] = e.cfg end
            box.frames[kind][i] = f:AddAuraSlot(key, FilterString(e), {
                candidateFilters = Filters(e),
                initializeFrame = function(button) INIT[kind](button, box, key, e) end,
            })
            box.made[kind] = i
            ColdNote(ck, "add", t0, kb0)
        else
            f:SetAuraSlotFilterString(key, FilterString(e))
            f:SetAuraSlotCandidateFilters(key, Filters(e))
            f:SetAuraSlotEnabled(key, true)
            ColdNote(ck, "set", t0, kb0)
        end
        local button, p = box.frames[kind][i], box.parts[key]
        if button and p then
            if K.Locked() then K.ovlStyle = true else STYLE[kind](button, p, e) end
        end
    end)
    if not ok then
        if K.Refused(err) then K.ovlStyle = true else geterrorhandler()(err) end
    end
end

-- (T-506) a queued slot add, run by the stage runner out of combat (or in PLAYER_REGEN_DISABLED, before the
-- lockdown). Reads the entry as it is NOW; a slot no list wants any more is not added (a later list queues it again).
local slotRetry = false
function K.RunSlotJob(job)
    local box, kind, i = job.h, job.kind, job.i
    box.pend = math.max(0, (box.pend or 1) - 1)
    if box.slotQ then box.slotQ[kind .. "#" .. i] = nil end
    local list = box.entries[kind]
    local e = list and list[i]
    local ran = false
    if e then
        local made = box.made[kind]
        if i == made + 1 then
            ApplySlot(box, kind, i, e, true)
            ran = box.made[kind] >= i
            if ran then
                K.stage.slotRun = K.stage.slotRun + 1
                K.stage.ovlRan = true
            end
        elseif i > made + 1 and not slotRetry then
            -- an earlier add of this kind failed: ask for the overlays again in a moment
            slotRetry = true
            C_Timer.After(1, function()
                slotRetry = false
                if K.ovlLast and not InCombatLockdown() then K.ApplyOverlays(K.ovlLast) end
            end)
        end
    end
    if box.pend == 0 then Refetch(box) end
    return ran
end

-- Slots from `from` on are not used now (they can't be removed: disabled).
local function DisableSlots(box, kind, from)
    for i = from, box.made[kind] do
        local key = OverlayKey(kind, box.unit, i)
        if kind == "full" then K.cfgOf[key] = nil end
        if kind == "buffswipe" then
            -- a slot that is off follows no icon any more
            local p = box.parts[key]
            if p and p.icon then K.UnmirrorIcon(p.icon) end
        elseif kind == "powertint" or kind == "salvo" then
            -- ... and a tint slot that is off is fed by no bar (T-203; the Salvo bar's slot too)
            local p = box.parts[key]
            if p then
                if p.entry and p.entry.tint == p then p.entry.tint = nil end
                p.entry = nil
            end
        end
        pcall(box.frame.SetAuraSlotEnabled, box.frame, key, false)
    end
end

----------------------------------------------------------------------------
-- Swap-only glows: a glow that shows while an aura is up AND the game shows a
-- replacement for the bar's spell (bar.replaced, Cooldowns.lua). The game
-- decides the aura half and addon code can't touch aura buttons in combat, so
-- the glow's slot sits in an aura container of its own whose parent is a
-- plain frame of ours, the gate: SetAlpha on that frame (never Show / Hide, a
-- move or a reparent) is the only thing done in combat. A gate is made once
-- and reused for whichever bar needs one (per unit: K.gates[unit][i]); spare
-- ones keep alpha 0 and a disabled slot.
----------------------------------------------------------------------------
K.gates = { player = {}, target = {} }
local gateFrames = {}          -- "unit#i" -> the plain frame (kept if its container failed)

local function GateBox(unit, i)
    local box = K.gates[unit][i]
    if box then return box end
    local name = unit .. "_" .. i
    local g = gateFrames[name]
    if not g then
        local okG, frame = pcall(CreateFrame, "Frame", "MyAuraBars_SwapGate_" .. name, UIParent)
        if not okG or not frame then return nil end
        g = frame
        g:SetSize(1, 1)
        g:SetPoint("CENTER")
        g:SetAlpha(0)
        gateFrames[name] = g
    end
    local t0, kb0 = dps(), heapKB("count")      -- (T-490 S0.3)
    local ok, f = pcall(CreateFrame, "AuraContainer", "MyAuraBars_SwapGateBox_" .. name, g, "CustomAuraContainerTemplate")
    ColdNote("gate", "create", t0, kb0)
    if not ok or not f or type(f.AddAuraSlot) ~= "function" then return nil end
    f:SetUnit(unit)
    if K.perfOff and not InCombatLockdown() then f:Hide() end   -- (T-422)
    f:SetSize(1, 1)
    f:SetPoint("CENTER")
    box = { frame = f, gate = g, unit = unit, made = { glow = 0 }, frames = { glow = {} }, parts = {},
        entries = { glow = {} }, alpha = 0 }
    K.gates[unit][i] = box
    return box
end

-- The gate follows the bar's replaced flag: SetAlpha only.
function K.GateBar(bar)
    if K.perfOff then return end    -- (T-422)
    local box = bar.swapGate
    if not box then return end
    local want = bar.replaced == true and 1 or 0
    if box.alpha == want then return end
    if pcall(box.gate.SetAlpha, box.gate, want) then box.alpha = want end
end

-- /mab debug: which gate a bar has and how open it is
function K.DescribeGate(bar)
    local box = bar.swapGate
    if not box then return "none" end
    local ok, a = pcall(box.gate.GetAlpha, box.gate)
    return ("%s#%d alpha=%s"):format(box.unit, tostring(box.index or "?"), ok and tostring(a) or "?")
end

-- Every gate lets go of its bar and closes. Done first, before anything is
-- handed out again: the bar objects change order at every rebuild, so a gate
-- may only be cleared while no new assignment exists. SetAlpha and our own
-- fields only, so it is also fine in combat.
local function ReleaseGates()
    for _, unit in ipairs({ "player", "target" }) do
        for _, box in ipairs(K.gates[unit]) do
            if box.bar then box.bar.swapGate = nil end
            box.bar = nil
            if pcall(box.gate.SetAlpha, box.gate, 0) then box.alpha = 0 else box.alpha = nil end
        end
    end
end

-- gated: unit -> the swap-only glow entries. Returns whether a bar got a gate.
local function ApplyGates(gated)
    ReleaseGates()
    local assigned = false
    for _, unit in ipairs({ "player", "target" }) do
        local list = gated[unit] or {}
        for i, e in ipairs(list) do
            local box = GateBox(unit, i)
            if box then
                SetBoxShown(box, true)      -- (T-452) a gate with a bar is shown before its slot is set up
                box.index = i
                box.bar = e.bar
                e.bar.swapGate = box
                ApplySlot(box, "glow", 1, e)
                box.entries.glow = { e }
                Refetch(box)        -- (T-452)
                assigned = true
            end
        end
        -- the spare gates: slot off, nothing to style
        for i = #list + 1, #K.gates[unit] do
            local box = K.gates[unit][i]
            box.entries.glow = {}
            DisableSlots(box, "glow", 1)
            SetBoxShown(box, false)         -- (T-452) a spare gate holds nothing: hidden, its events off
        end
    end
    return assigned
end

-- entries: { { kind, bar = our Bar, unit = "player"|"target", ids, mine, cfg }, ... }
-- The buff colours of the class resources (T-203): entries { kind = "powertint", unit = "player",
-- ids = { spell }, mine = false, anchor, fills, color, prio, count } made by Resources.lua. They
-- join whatever the bars ask for (K.ovlLast) in the same overlay container.
K.tints = {}
K.ovlLast = nil
function K.SetTints(list)
    K.tints = list or {}
    if not K.Ready() then return end
    K.ApplyOverlays(K.ovlLast or {})
end

function K.ApplyOverlays(entries)
    if not K.Ready() then return end
    if InCombatLockdown() then
        -- the rebuild already gave the bar objects to other auras: the gates
        -- let go of theirs now and stay closed until the pass at combat end
        ReleaseGates()
        K.ovlPending = entries
        K.ovlLast = entries
        return
    end
    K.ovlPending = false
    K.ovlLast = entries
    if #K.tints > 0 then
        local merged = {}
        for _, e in ipairs(entries) do merged[#merged + 1] = e end
        for _, e in ipairs(K.tints) do merged[#merged + 1] = e end
        entries = merged
    end
    local lists = { player = {}, target = {} }
    local gated = { player = {}, target = {} }
    for _, unit in pairs({ "player", "target" }) do
        for _, k in ipairs(K.KINDS) do lists[unit][k] = {} end
    end
    for _, e in ipairs(entries) do
        local l = lists[e.unit] and lists[e.unit][e.kind]
        if l and #e.ids > 0 then
            -- swap-only: only on a cooldown bar; on any other source the flag is ignored
            local g = e.kind == "glow" and e.cfg and e.cfg.glowAura
            if g and g.swapOnly == true and e.cfg.source == "cooldown" then
                local gl = gated[e.unit]
                gl[#gl + 1] = e
            else
                l[#l + 1] = e
            end
        end
    end
    for unit, kinds in pairs(lists) do
        local any = false
        for _, l in pairs(kinds) do if #l > 0 then any = true end end
        local box = (any or K.ovl[unit]) and OverlayBox(unit)
        if box then
            if any then SetBoxShown(box, true) end      -- (T-452) shown before its slots are set up
            for _, kind in ipairs(K.KINDS) do
                local list = kinds[kind]
                for i, e in ipairs(list) do ApplySlot(box, kind, i, e) end
                DisableSlots(box, kind, #list + 1)
                box.entries[kind] = list
            end
            if not any then SetBoxShown(box, false) end -- nothing in it: hidden, its events off
            if (box.pend or 0) == 0 then Refetch(box) end   -- (T-506) with slot adds queued: after the last of them
        end
    end
    -- the gates last; the bars' own state is read again at once (a reused bar
    -- object may still hold another spell's flag)
    if ApplyGates(gated) and NS.Cooldowns and NS.Cooldowns.UpdateAll then
        NS.Cooldowns.UpdateAll()
    end
    -- fresh tint slots start empty: the resource bars feed them again at once (a pass that
    -- waited for the end of combat would otherwise leave them at 0 until the next power event)
    if #K.tints > 0 and K.onTintsApplied then pcall(K.onTintsApplied) end
end

-- every overlay container: the unit ones and the gated glows' own
local function EachOverlayBox()
    local list = {}
    for _, box in pairs(K.ovl) do list[#list + 1] = box end
    for _, unit in ipairs({ "player", "target" }) do
        for _, box in ipairs(K.gates[unit]) do list[#list + 1] = box end
    end
    return list
end

-- restyle (out of combat), e.g. after a style change
function K.StyleOverlays()
    if K.Locked() then
        K.ovlStyle = true
        return
    end
    K.ovlStyle = false
    for _, box in ipairs(EachOverlayBox()) do
        for _, kind in ipairs(K.KINDS) do
            for i, e in ipairs(box.entries[kind] or {}) do
                local key = OverlayKey(kind, box.unit, i)
                local button, p = box.frames[kind][i], box.parts[key]
                if button and p and not pcall(STYLE[kind], button, p, e) then K.ovlStyle = true end
            end
        end
    end
end

-- like the bars' containers, the target overlays follow target changes
local ovlEvents = CreateFrame("Frame")
ovlEvents:RegisterEvent("PLAYER_TARGET_CHANGED")
ovlEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
function K.OnOverlayEvent(_, event)
    if K.perfOff then return end    -- (T-422)
    if event == "PLAYER_TARGET_CHANGED" then
        -- (T-452) a full template rebuild per container: only one that has something to show. The overlay
        -- box needs an enabled slot (SlotsIn, our own lists); a gate needs the bar it serves (box.bar).
        -- A box that gets its first slot / bar is configured then, which rebuilds it by itself.
        local box = K.ovl.target
        if box and SlotsIn(box) > 0 then pcall(box.frame.UpdateAllAuras, box.frame) end
        for _, gbox in ipairs(K.gates.target) do
            if gbox.bar then pcall(gbox.frame.UpdateAllAuras, gbox.frame) end
        end
    elseif K.ovlPending then
        K.ApplyOverlays(K.ovlPending)
    end
end
ovlEvents:SetScript("OnEvent", function(...) K.OnOverlayEvent(...) end)

----------------------------------------------------------------------------
-- (T-515) PRE-CREATED CONTAINERS. A cold container costs 0.2-1.0 ms to create (player 0.5, target 0.85-1.0,
-- measuring clone 0.55, overlay 0.2-0.3), about 1.0 ms of the 2.3-2.7 ms the login build spends in K.Apply, in the
-- tick the game counts. K.PreCreate makes the ones the saved setup of the spec the game reports now will need, in
-- ADDON_LOADED (out of combat; the game does not count that time), through the same K.Box / EnsureRowFrames /
-- OverlayBox the build uses: they are simply already there when K.Apply asks. Only the frames are made:
--   * no aura group is added and nothing is anchored to a container (a container gets its forbidden aspect at its first
--     AddAuraGroup, Blizzard_CustomAuraContainer.lua:325; the made < 1 rule of T-496 stays; the row frames' own helper
--     is a plain frame with DisableUntrustedLayoutScriptsTemplate, not anchored to anything here);
--   * every one is Hidden (holder.off) with no groups and no points of ours: K.Apply's Configure shows the ones it
--     fills (SetBoxShown, which also asks for the refetch) and hides the rest, as it does for any empty container.
-- The prediction reads the saved data only (rawget, never NS.SpecData, nothing created in it) and is a guess: a bar the
-- talents unload, a spec that turns out another one, or a group made later leaves a spare hidden container (about
-- 46 KB each) or one that K.Apply still has to create, exactly as before. In combat (an in-combat reload) nothing is
-- made here.
----------------------------------------------------------------------------
K.pre = { box = 0, clone = 0, ovl = 0, ms = 0, kb = 0 }
function K.PreCreate()
    local P = K.pre
    if InCombatLockdown() or NS.inAddonLoaded ~= true or K.perfOff then return 0 end
    local D = NS.Display
    local db = NS.db
    local specs = type(db) == "table" and rawget(db, "specs")
    local groups = type(db) == "table" and rawget(db, "groups")
    if type(specs) ~= "table" or type(groups) ~= "table" or not D or type(D.groups) ~= "table" then return 0 end
    -- (T-517) the spec D.PreMake chose (D.premadeSpec): the game's while its spec data is initialized, else the key the last
    -- build of this character ran with (NS.LastSpec). The game's own key at ADDON_LOADED of a fresh login is another
    -- spec's (91 for 93), so NS.SpecKey is never used here. Made only when that key is sure enough: the game's data is
    -- initialized, or it is the saved prediction; a first login (no saved spec) or a stale guess makes nothing and the
    -- build creates the containers as before.
    local key = D.premadeSpec
    P.spec = key
    if type(key) ~= "string" then P.skip = "no spec chosen by the pre-make" return 0 end
    if not NS.SpecInitialized() and key ~= (NS.LastSpec and NS.LastSpec()) then
        P.skip = "spec data not initialized and no saved last spec for this character"
        return 0
    end
    P.skip = nil
    local sd = rawget(specs, key)
    if type(sd) ~= "table" then P.skip = "no saved setup for spec " .. key return 0 end
    local order, bars = rawget(sd, "groupOrder"), rawget(sd, "bars")
    if type(order) ~= "table" or type(bars) ~= "table" then return 0 end
    if not K.Ready() then return 0 end
    local t0, kb0 = dps(), heapKB("count")
    -- what each premade group of the spec is expected to hold
    local want = {}
    for _, gid in ipairs(order) do
        local g = type(gid) == "string" and D.groups[gid] and rawget(groups, gid)
        if type(g) == "table" and not rawget(g, "disabled") and type(g.style) == "table" then
            want[gid] = { player = 0, target = 0, own = 0, s = g.style, g = g }
        end
    end
    local ovl = { player = false, target = false }
    local function Unit(u) return u == "target" and "target" or "player" end
    for _, cfg in ipairs(bars) do
        local gid = type(cfg) == "table" and rawget(cfg, "group")
        local w = gid and want[gid]
        if w and cfg.enabled then
            local src = cfg.source
            if w.s.display == "resources" then
                -- pip overlays (a charge spell's bar is fed by Cooldowns instead)
                if not (cfg.charges == true and src == "cooldown") then ovl[Unit(src)] = true end
            else
                if src == "player" or src == "target" then
                    if cfg.showMissing == true then ovl[src] = true else w[src] = w[src] + 1 end
                elseif src == "selfdebuff" then
                    w.player = w.player + 1
                elseif src == "cooldown" or src == "item" or src == "totem" then
                    w.own = w.own + 1
                end
                local sa = cfg.stackAura
                if type(sa) == "table" and type(sa.ids) == "table" and #sa.ids > 0 then ovl[Unit(sa.unit)] = true end
                local bs = cfg.buffSwipe
                if src == "cooldown" and type(bs) == "table" and type(bs.ids) == "table" and #bs.ids > 0 then
                    ovl[Unit(bs.unit)] = true
                end
                local ga = cfg.glowAura
                if type(ga) == "table" and type(ga.ids) == "table" and #ga.ids > 0 then ovl[Unit(ga.unit)] = true end
            end
        end
    end
    -- debuffs on me by kind: a player-container group per live group that asks for kinds
    for gid, w in pairs(want) do
        local t = w.g.selfDebuffs
        if type(t) == "table" and (t.boss == true or t.dispel == true or t.mine == true) and w.s.display ~= "resources" then
            w.player = w.player + 1
            w.kind = true
        end
    end
    local made = 0
    local function Count(kind, before)
        if before then return end
        P[kind] = P[kind] + 1
        made = made + 1
    end
    for gid, w in pairs(want) do
        for _, unit in ipairs(K.UNITS) do
            if w[unit] > 0 then
                local before = K.boxes[gid] and K.boxes[gid][unit]
                local box = K.Box(gid, unit)
                if box then
                    Count("box", before)
                    SetBoxShown(box, false)
                end
            end
        end
        -- a centred one-row group: the helper frame and a measuring container per unit that has entries (MakePlan)
        local s = w.s
        local per = math.max(1, s.perRow or 8)
        if s.display == "icons" and not NS.IconColumns(s) and s.growH == "CENTER" and not w.kind
            and w.own <= per and ((w.own > 0 and w.player + w.target > 0) or (w.player > 0 and w.target > 0)) then
            local fr0 = K.rowFrames[gid]
            local had = { player = fr0 and fr0.clone.player, target = fr0 and fr0.clone.target }
            if EnsureRowFrames(gid, { mode = "center", n = { player = w.player, target = w.target } }) then
                local fr = K.rowFrames[gid]
                for _, unit in ipairs(K.UNITS) do
                    local cl = fr and fr.clone[unit]
                    if cl then
                        Count("clone", had[unit])
                        SetBoxShown(cl, false)
                    end
                end
            end
        end
    end
    for _, unit in ipairs(K.UNITS) do
        if ovl[unit] then
            local before = K.ovl[unit]
            local box = OverlayBox(unit)
            if box then
                Count("ovl", before)
                SetBoxShown(box, false)
            end
        end
    end
    P.ms, P.kb = P.ms + (dps() - t0), P.kb + (heapKB("count") - kb0)
    return made
end

----------------------------------------------------------------------------
-- Measuring the containers' cost (T-422; /mab perf, Debug/Probe.lua)
----------------------------------------------------------------------------

-- (T-534) PerfCounts / PerfDisable moved to the diagnostics part (Debug/Report.lua): they read K.boxes, K.rowFrames,
-- K.ovl, K.gates and K.parts, all public fields.
