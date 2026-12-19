-- DebuffCountFrame: the debuff counters on screen: one frame per slot, the debuff's icon with "applied / in combat" (e.g. 3/5)
-- above it (T-805, T-826, T-837; design _scratch\debuff-counters-design.md §4).
-- Owner: Stylist (Bars & options UI). Load: core, after Features\DebuffCount.lua (the engine, NS.DebuffCount).
-- Must not: read an enemy's aura or a secret size / position, use a secret value, call a protected function, show / hide /
--   move / resize / re-parent anything that touches the game's aura containers in combat, write saved settings except
--   through the engine's K.SetField.
--
-- A slot is the position of an ENABLED entry in the current spec's list (K.SlotEntry(slot)); slot k has its own frame frames[k]
-- and its own chain of game aura containers (K.Attach(k, ...), K.ChainEnd(k)). The frame belongs to the slot, not to the entry:
-- when the list changes, the frame takes the new entry's icon, sizes and place.
--
-- The number "applied" is never read. The engine chains one game-drawn aura container per nameplate (one is a cell long when its
-- enemy carries your debuff, nothing otherwise) and the game lays the chain out, so the far end of the chain sits count * cell
-- above where it starts. Here that chain (the "mark host", alpha 0: the marks are invisible) is only a ruler:
--   * a clip window (SetClipsChildren) sits where the chain starts, one cell tall;
--   * inside it a strip (created with DisableUntrustedLayoutScriptsTemplate, because it is anchored to a game container) hangs
--     from the chain's far end; the digits "0".."20" are plain FontStrings one cell apart, going down from the strip's bottom,
--     so the window shows exactly the digit for the number of enemies that carry the debuff (the odometer);
--   * a plain "/N" FontString beside it shows the enemies in combat (the engine's one plain count, the same on every counter).
-- The strip and window are NOT children of the mark host (alpha 0 would hide them); they are children of the slot's root.
-- In combat (container.alpha-gate, lessons.stylist.container-ancestors-alpha-only): only "/N":SetText and root:SetAlpha run.
-- Everything else (build, layout, place, attach, anchoring the strip, hiding an unused slot) runs out of combat and only when
-- something changed. While a slot's chain is not complete the window shows "–" (a plain FontString in the digit's place). If
-- anchoring the strip is refused, the frame shows the plain enemies-in-combat number alone.
-- Unlock mode: one record per saved entry, id "debuffcount:<uid>", registered at ADDON_LOADED for every entry of every spec in the
-- profile (EllesmereUI registers its movers once at login) and again whenever the lists change. shown() = the uid is an enabled
-- entry of the current spec. Only a slot's root is measured or moved (the strip's place is secret and never read).
-- Settings: the entries (NS.db.debuffCounters, see the engine): enabled, icon, iconSize, numberSize, pos; all written through
-- K.SetField. Nothing is saved by this file.
local ADDON, NS = ...

local F = {}
NS.DebuffCounterFrames = F

local issecret = issecretvalue or function() return false end
local DC = NS.DebuffCount

local SIZES = (DC and DC.SIZES) or { iconSize = { 36, 16, 96 }, numberSize = { 18, 8, 48 } }     -- key -> { default, min, max }
local FALLBACK_ICON = 134400             -- the question mark, when a spell's picture is not known
local TOP_GAP = 2                        -- between the icon and the number line
local DASH = "\226\128\147"              -- "–" (en dash, UTF-8): the digit's place while the chain is not complete

-- true in combat, and in the PLAYER_REGEN_DISABLED frame where InCombatLockdown() is still false (the engine's own flag)
local function Locked()
    return (DC and DC.Locked and DC.Locked()) or InCombatLockdown()
end

local maxSlot = 0                        -- the highest slot a frame was made for (a failed build can leave a hole below it)
local frames = {}                        -- frames[slot] = { root, icon, number, previewNum, markHost, window, strip, digits, ... }
local preview = false                    -- unlock mode is open: every counter shows a sample

----------------------------------------------------------------------------
-- The entry's numbers
----------------------------------------------------------------------------

local function Size(entry, key)
    local def = SIZES[key]
    local v = entry and entry[key]
    if type(v) ~= "number" or issecret(v) then return def[1] end
    return math.max(def[2], math.min(def[3], v))
end

local function Cell(entry) return Size(entry, "numberSize") + 2 end
-- The number block is [window][/N]. Each part is only as wide as the widest text it can show, estimated per character
-- (an outlined digit is about 0.65 of the size wide): the window "20", or "N+" (3 characters) when the cap is under the maximum;
-- the plain part "/20". Never measured: the digits on the strip are drawn by the game's layout.
local PER_CHAR, OUTLINE_PAD = 0.7, 4        -- (slack for wide fonts and the outline: a too narrow FontString would cut "20" to "2...")
local function DigitWidth(entry)
    local under = DC and DC.Cap and DC.CAP and DC.Cap() < DC.CAP
    return math.ceil(Size(entry, "numberSize") * PER_CHAR * (under and 3 or 2)) + OUTLINE_PAD
end
-- only the unlock box of Left / Right uses this: the "/N" FontString itself has no width and can't be cut
local function SlashWidth(entry) return math.ceil(Size(entry, "numberSize") * PER_CHAR * 3) + OUTLINE_PAD end

-- the font of a counter: its own, else the shared one (K.Font()), else nil (the addon's default)
local function FontOf(entry)
    local v = entry and entry.font
    if type(v) == "string" and not issecret(v) and v ~= "" then return v end
    local ok, shared = pcall(function() return DC and DC.Font and DC.Font() end)
    if ok and type(shared) == "string" and not issecret(shared) and shared ~= "" then return shared end
    return nil
end

-- where the number block sits against the icon (T-844): the entry's textAnchor when it is a known one, else the default
local ANCHORS = {}
for _, a in ipairs((DC and DC.TEXT and DC.TEXT.anchors) or { "TOP", "BOTTOM", "LEFT", "RIGHT", "CENTER" }) do ANCHORS[a] = true end
local DEFAULT_ANCHOR = (DC and DC.TEXT and DC.TEXT.defaultAnchor) or "TOP"

local function AnchorOf(entry)
    local a = entry and entry.textAnchor
    if type(a) == "string" and not issecret(a) and ANCHORS[a] then return a end
    return DEFAULT_ANCHOR
end

local function Offset(entry, key)
    local v = entry and entry[key]
    if type(v) ~= "number" or issecret(v) then return 0 end
    return v
end

-- The root (and the unlock box) is the icon plus one text line above or below it: icon wide, icon + gap + one cell high (as
-- before T-844, so a saved place does not move); the number block may hang out sideways. On the icon: the icon only. Left or
-- right: the icon, the gap and the whole (tight) block. The text offsets are not counted.
local function Geo(entry)
    local s, c = Size(entry, "iconSize"), Cell(entry)
    local a = AnchorOf(entry)
    if a == "LEFT" or a == "RIGHT" then return DigitWidth(entry) + SlashWidth(entry) + TOP_GAP + s, math.max(s, c) end
    if a == "CENTER" then return s, s end
    return s, s + TOP_GAP + c
end

-- the place of a slot whose entry has none: CENTER, each slot a row lower (by its own box, so the defaults do not overlap)
local function DefaultPos(slot, entry)
    local _, h = Geo(entry)
    return { point = "CENTER", relTo = "UIParent", relPoint = "CENTER", x = 0,
        y = -120 - ((slot or 1) - 1) * (h + 8) }
end

local function PosOf(slot, entry)
    local p = entry and entry.pos
    if type(p) == "table" and not issecret(p) then return p end
    return DefaultPos(slot, entry)
end

local function PosSig(pos)
    return table.concat({ tostring(pos.point), tostring(pos.relTo), tostring(pos.relPoint), tostring(pos.x), tostring(pos.y) }, ":")
end

-- the picture: the entry's own, else the first spell's (asked out of combat only, accepted when plain), cached on the frame
local function IconOf(f, entry)
    if type(entry.icon) == "number" then return entry.icon end
    local id = entry.spellIDs and entry.spellIDs[1]
    if f and f.texID == id and f.tex then return f.tex end
    if id and C_Spell and C_Spell.GetSpellTexture and not Locked() then
        local ok, t = pcall(C_Spell.GetSpellTexture, id)
        if ok and not issecret(t) and (type(t) == "number" or type(t) == "string") then
            if f then f.tex, f.texID = t, id end
            return t
        end
    end
    return FALLBACK_ICON
end

----------------------------------------------------------------------------
-- A slot's frame
----------------------------------------------------------------------------

-- a FontString with its font set at once: SetText on a FontString with no font raises "Font not set"
local function NewText(parent, size)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    NS.Media.SetFont(fs, nil, size, "OUTLINE")
    return fs
end

-- Built in one piece: everything is made into locals and the table is returned only when the whole build worked, so an error
-- leaves nothing half-made (the next call builds again). A failed build hides what it made and goes to NS.Error.
local function MakeFrames(slot)
    -- (T-854) a root that may be anchored onto a bar (SetAllPoints) needs the template too: the bar can hang from a point the
    -- game's containers compute, and a frame anchored to one must have it. Plain root when the template is refused: no attach.
    local r
    local canAttach = true
    local okT, made = pcall(CreateFrame, "Frame", nil, UIParent, "DisableUntrustedLayoutScriptsTemplate")
    if okT and made then
        r = made
    else
        r, canAttach = CreateFrame("Frame", nil, UIParent), false
    end
    local f
    local ok, err = pcall(function()
        r:SetFrameStrata("MEDIUM")
        r:SetClampedToScreen(true)
        local edge = r:CreateTexture(nil, "BACKGROUND")      -- the black 1 px edge, like the addon's icons
        edge:SetColorTexture(0, 0, 0, 1)
        local ic = r:CreateTexture(nil, "ARTWORK")
        ic:SetPoint("CENTER", edge, "CENTER")
        ic:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        local size = SIZES.numberSize[1]
        local holder = CreateFrame("Frame", nil, r)          -- the number block's box: [window][/N]; NOT a child of the mark host
        local num = NewText(r, size)                         -- the plain "/N" (or the whole number on the fallback)
        local prev = NewText(r, size)                        -- the sample or the dash shown in the window's place
        local host = CreateFrame("Frame", nil, r)            -- the chain's ruler: invisible, the engine puts the containers under it
        host:SetAlpha(0)
        local win = CreateFrame("Frame", nil, r)             -- the clip window and the strip: children of root, never of the host
        win:SetClipsChildren(true)
        local st = CreateFrame("Frame", nil, win, "DisableUntrustedLayoutScriptsTemplate")
        local ds = {}
        for k = 0, (DC and DC.CAP) or 20 do
            local fs = NewText(st, size)
            fs:SetText(tostring(k))
            ds[k] = fs
        end
        r:Hide()
        f = { slot = slot, root = r, edge = edge, icon = ic, holder = holder, number = num, previewNum = prev, markHost = host, window = win,
            strip = st, digits = ds, state = "pending", canAttach = canAttach, baseLevel = r:GetFrameLevel() }
    end)
    if not ok then
        r:Hide()
        NS.Error("debuff counter build", tostring(err))
        return nil
    end
    return f
end

local function Ensure(slot)
    local f = frames[slot]
    if f then return f end
    f = MakeFrames(slot)          -- (nil on an error: the next call tries again)
    frames[slot] = f
    if f and slot > maxSlot then maxSlot = slot end
    return f
end

----------------------------------------------------------------------------
-- Shown on a bar or icon (T-854, _scratch\debuff-counter-attach-design.md)
----------------------------------------------------------------------------
-- entry.attach = { gid, spell } names one of our own displays (NS.Display.CounterTarget). When it resolves, the root takes that
-- display's box (anchored, NOT parented: a hidden parent would hide the game's containers under it and they would stop counting),
-- the edge and icon are hidden, and the number block sits against the root as against the icon. Resolving, anchoring, strata and
-- level run out of combat only. In combat the only writers are number:SetText and ApplyAlpha.

-- the one writer of root:SetAlpha (SyncSlot, the show / hide hooks and the rebuild listener)
local function ApplyAlpha(f)
    local on = (f.live or f.preview) and (not f.attached or f.barVisible) and not f.blank
    f.root:SetAlpha(on and 1 or 0)
end

local byFrame = setmetatable({}, { __mode = "k" })      -- a bar frame -> the slot it drives
local hooked = setmetatable({}, { __mode = "k" })       -- a bar frame -> its show / hide hooks are installed (once)

-- our own bar frame shown or hidden (also its group's): only the plain flag and the alpha. IsVisible, not IsShown: a hidden
-- parent fires OnHide while IsShown stays true. A secret answer counts as not visible.
local function BarFlip(self)
    local slot = byFrame[self]
    local f = slot and frames[slot]
    if not (f and f.attachObj and f.attachObj.f == self) then return end       -- (a frame that now belongs to another counter)
    local v = self:IsVisible()
    f.barVisible = (not issecret(v)) and v == true
    ApplyAlpha(f)
end

local function InstallHooks(bf)
    if hooked[bf] then return end
    hooked[bf] = true
    local ok, err = pcall(function()
        bf:HookScript("OnShow", BarFlip)
        bf:HookScript("OnHide", BarFlip)
    end)
    if not ok then NS.Error("debuff counter hooks", tostring(err)) end
end

local function HasSpell(entry, spell)
    for _, id in ipairs(entry.spellIDs or {}) do if id == spell then return true end end
    return false
end

-- Find the display again and take its box, or go back to the own icon. Out of combat only (the caller checks). Re-copies the
-- strata and level every time (a group's strata can change through a rebuild) and re-reads the visibility.
local function ResolveAttach(f, slot, entry)
    local key = entry.attach
    local D = NS.Display
    local o
    if f.canAttach and type(key) == "table" and type(key.gid) == "string" and type(key.spell) == "number"
        and HasSpell(entry, key.spell) and D and D.CounterTarget then
        local okT, res = pcall(D.CounterTarget, key.gid, key.spell)
        if okT and type(res) == "table" and res.f then o = res elseif not okT then NS.Error("debuff counter target", tostring(res)) end
    end
    local oldFrame = f.attachObj and f.attachObj.f
    if o then
        if oldFrame and oldFrame ~= o.f and byFrame[oldFrame] == slot then byFrame[oldFrame] = nil end
        local ok, err = pcall(function()
            if oldFrame ~= o.f or not f.attached then
                f.root:SetClampedToScreen(false)
                f.root:ClearAllPoints()
                f.root:SetAllPoints(o.f)
            end
            f.root:SetFrameStrata(o.f:GetFrameStrata())
            f.root:SetFrameLevel(o.f:GetFrameLevel() + 6)
        end)
        if ok then
            f.attachObj, f.attachCfg, f.attached = o, o.cfg, true
            byFrame[o.f] = slot
            InstallHooks(o.f)
            local v = o.f:IsVisible()
            f.barVisible = (not issecret(v)) and v == true
            f.blank = false
            return
        end
        NS.Error("debuff counter attach to bar", tostring(err))
    end
    -- own icon (nothing resolved, or the anchor was refused)
    if oldFrame and byFrame[oldFrame] == slot then byFrame[oldFrame] = nil end
    local was = f.attached
    f.attachObj, f.attachCfg, f.attached, f.barVisible, f.blank = nil, nil, false, false, false
    if was then
        f.root:SetClampedToScreen(true)
        f.root:SetFrameStrata("MEDIUM")
        f.root:SetFrameLevel(f.baseLevel or 1)
    end
end

-- sizes, edges and the parts' places for this entry (out of combat)
local function Layout(f, entry)
    local s, n = Size(entry, "iconSize"), Size(entry, "numberSize")
    local c, w, nw = Cell(entry), DigitWidth(entry), SlashWidth(entry)
    local cap = DC and DC.Cap and DC.Cap() or 20
    local maxCap = DC and DC.CAP or 20
    local font = FontOf(entry)
    local a, tx, ty = AnchorOf(entry), Offset(entry, "textX"), Offset(entry, "textY")
    local rw, rh = Geo(entry)
    local on = f.attached == true     -- shown on a bar: the root has the bar's box (SetAllPoints), no own size, edge and icon hidden
    if not on then f.root:SetSize(rw, rh) end
    f.edge:SetShown(not on)
    f.icon:SetShown(not on)
    local ref = on and f.root or f.edge
    f.w, f.c = w, c                -- (f.w is the seam of the block)
    -- Why "3/5" looked spaced: the digit is right-justified, so its box edge is exactly the seam, but the ink stops short of
    -- the box by the digit's right side bearing plus the outline, and the "/" starts after its own left bearing. Nothing adds a
    -- space to the text. The "/N" text is pulled left over the seam by that much (the window, the strip and the digits stay).
    f.pull = math.max(1, math.floor(n * 0.12 + 0.5))
    -- the icon on the side away from the text, the number block against it, then the offsets
    f.edge:ClearAllPoints()
    f.edge:SetSize(s, s)
    f.holder:ClearAllPoints()
    f.holder:SetSize(w + nw, c)
    -- (above, below or on the icon: the slash, at the seam of the block, sits at the icon's middle)
    if a == "TOP" then
        f.edge:SetPoint("BOTTOM", f.root, "BOTTOM")
        f.holder:SetPoint("BOTTOMLEFT", ref, "TOP", -w + tx, TOP_GAP + ty)
    elseif a == "BOTTOM" then
        f.edge:SetPoint("TOP", f.root, "TOP")
        f.holder:SetPoint("TOPLEFT", ref, "BOTTOM", -w + tx, -TOP_GAP + ty)
    elseif a == "LEFT" then
        f.edge:SetPoint("RIGHT", f.root, "RIGHT")
        f.holder:SetPoint("RIGHT", ref, "LEFT", -TOP_GAP + tx, ty)
    elseif a == "RIGHT" then
        f.edge:SetPoint("LEFT", f.root, "LEFT")
        f.holder:SetPoint("LEFT", ref, "RIGHT", TOP_GAP + tx, ty)
    else
        f.edge:SetPoint("CENTER", f.root, "CENTER")
        f.holder:SetPoint("LEFT", ref, "CENTER", -w + tx, ty)
    end
    f.icon:SetSize(s - 2, s - 2)
    -- the number block: [window w] [/N w], the slash at the holder's middle
    f.window:ClearAllPoints()
    f.window:SetPoint("BOTTOMLEFT", f.holder, "BOTTOMLEFT")
    f.window:SetSize(w, c)
    NS.Media.SetFont(f.number, font, n, "OUTLINE")
    f.number:SetWidth(0)             -- (no width: it takes the width of its text and can never be cut)
    f.number:SetHeight(c)
    f.number:SetWordWrap(false)
    f.number:SetJustifyV("MIDDLE")
    NS.Media.SetFont(f.previewNum, font, n, "OUTLINE")
    f.previewNum:ClearAllPoints()
    f.previewNum:SetPoint("BOTTOMLEFT", f.holder, "BOTTOMLEFT")
    f.previewNum:SetSize(w, c)
    f.previewNum:SetWordWrap(false)
    f.previewNum:SetJustifyH("RIGHT")
    f.previewNum:SetJustifyV("MIDDLE")
    -- the chain starts at the window's bottom (its first container sits on this frame's BOTTOMLEFT)
    f.markHost:ClearAllPoints()
    f.markHost:SetPoint("BOTTOMLEFT", f.window, "BOTTOMLEFT")
    f.markHost:SetSize(c, c)
    f.strip:SetSize(w, c)
    for k, fs in pairs(f.digits) do
        NS.Media.SetFont(fs, font, n, "OUTLINE")
        -- with a cap under the maximum the chain can't tell the cap from more: its digit reads "N+"
        fs:SetText((k == cap and cap < maxCap) and (k .. "+") or tostring(k))
        fs:SetSize(w, c)
        fs:SetWordWrap(false)
        fs:SetJustifyH("RIGHT")
        fs:SetJustifyV("MIDDLE")
        fs:ClearAllPoints()
        fs:SetPoint("BOTTOMRIGHT", f.strip, "BOTTOMRIGHT", 0, -k * c)      -- digit k: bottom = strip bottom - k cells
    end
    f.mode = nil                 -- (the number goes to its place again)
end

local function Place(f, slot, entry)
    NS.Unlock.ApplyPos(f.root, PosOf(slot, entry))
end

-- hand the slot's chain to the engine: out of combat only (it refuses in combat)
local function AttachMarks(f, slot, entry)
    if not (DC and DC.Attach) or Locked() then return end
    local cell = Cell(entry)
    if f.attachedCell == cell and f.attachedHost == f.markHost then return end
    local ok, res = pcall(DC.Attach, slot, f.markHost, { size = cell, gap = 0, grow = "UP" })
    if not ok then NS.Error("debuff counter attach", tostring(res)) return end
    if res ~= true then return end               -- (not now: the next sync asks again)
    f.attachedCell, f.attachedHost = cell, f.markHost
    f.stripOK = false                            -- (the cell changed: hang the strip again)
end

-- hang the strip from the chain's far end: its BOTTOM-left at the end's TOP-left, one unit down (the end's top edge is the
-- host's bottom + count * cell + 1, so the strip's bottom = host bottom + count * cell). Out of combat only.
local function HangStrip(f, slot)
    if f.stripFailed or Locked() then return end
    local endBox = DC and DC.ChainEnd and DC.ChainEnd(slot)
    if f.stripOK and endBox == f.endBox then return end
    f.stripOK = false
    if not endBox or f.attachedHost ~= f.markHost then f.state = "pending" return end
    local ok, err = pcall(function()
        f.strip:ClearAllPoints()
        f.strip:SetPoint("BOTTOMLEFT", endBox, "TOPLEFT", 0, -1)
    end)
    if not ok then
        f.stripFailed = true
        f.state = "fallback: anchor refused"
        NS.Error("debuff counter strip", tostring(err))
        f.strip:ClearAllPoints()
        return
    end
    f.stripOK, f.endBox = true, endBox
    f.state = "strip"
end

-- the chain may not be made yet (the engine builds it a little after login, one container per frame): try again out of combat
local function Retry(f)
    if f.stripOK or f.stripFailed or f.retry or (f.tries or 0) >= 30 then return end
    f.tries = (f.tries or 0) + 1
    f.retry = true
    C_Timer.After(1, function()
        f.retry = false
        if not Locked() then F.Sync() end
    end)
end

-- what the window holds: "strip" (the digits), "dash" (the chain is not ready), "sample" (unlock preview), "plain" (fallback)
local function ApplyMode(f, mode)
    if f.mode == mode then return end
    f.mode = mode
    f.previewNum:SetShown(mode == "dash" or mode == "sample")
    if mode == "sample" then f.previewNum:SetText("3") elseif mode == "dash" then f.previewNum:SetText(DASH) end
    f.window:SetShown(mode == "strip")
    f.number:ClearAllPoints()
    if mode == "plain" then
        -- the whole number alone, in the middle of the block
        f.number:SetPoint("CENTER", f.holder, "CENTER")
        f.number:SetJustifyH("CENTER")
    else
        f.number:SetPoint("BOTTOMLEFT", f.holder, "BOTTOMLEFT", (f.w or 0) - (f.pull or 0), 0)
        f.number:SetJustifyH("LEFT")
    end
end

-- the one place a slot's frame is decided. In combat only number:SetText and root:SetAlpha run (`combat` is passed by the
-- PLAYER_REGEN_DISABLED handler, where InCombatLockdown() is still false).
local function SyncSlot(slot, entry, combat)
    local f = frames[slot]
    local live = entry ~= nil and (combat or (DC.Count() or 0) > 0)
    if not combat then
        -- out of combat: set up, show or hide
        if not entry then
            if f and f.root:IsShown() then f.root:Hide() end
            return
        end
        f = Ensure(slot)
        if not f then return end                     -- (the build failed and was reported: try again at the next sync)
        f.uid = entry.uid
        ResolveAttach(f, slot, entry)                -- (the display it sits on, or the own icon; the saved pos is never touched)
        local tex = IconOf(f, entry)
        local pos = PosOf(slot, entry)
        local now = table.concat({ Size(entry, "iconSize"), Size(entry, "numberSize"), tostring(tex), PosSig(pos),
            DC.Cap and DC.Cap() or 20, tostring(FontOf(entry)), AnchorOf(entry), Offset(entry, "textX"), Offset(entry, "textY"),
            f.attached and "bar" or "icon" }, "|")
        if now ~= f.sig then
            Layout(f, entry)
            if not f.attached then Place(f, slot, entry) end
            f.icon:SetTexture(tex)
            f.sig = now                              -- (only after it all worked: an error retries at the next sync)
        end
        if not f.root:IsShown() then f.root:Show() end
        AttachMarks(f, slot, entry)
        HangStrip(f, slot)
        Retry(f)
        local samples = preview and not live
        ApplyMode(f, samples and "sample" or (f.stripOK and "strip") or (f.stripFailed and "plain") or "dash")
    elseif not f or not f.root:IsShown() then
        return                                       -- (never set up, or hidden: nothing to change in combat)
    elseif not entry then
        f.root:SetAlpha(0)                           -- (an unused slot: hidden for good after the fight)
        return
    end
    f.live, f.preview = live, preview == true
    local n = DC.Count()
    n = type(n) == "number" and n or 0
    if preview and not live then n = 5 end
    -- the plain "/N" (or the whole number alone while the strip is not in place)
    f.number:SetText(f.mode == "plain" and tostring(n) or ("/" .. n))
    ApplyAlpha(f)
end

----------------------------------------------------------------------------
-- Unlock records: one per saved entry
----------------------------------------------------------------------------

local records = {}                   -- uid -> true, once registered

local function SlotOf(uid)
    if not DC then return nil end
    for k = 1, DC.Slots() do
        local e = DC.SlotEntry(k)
        if e and e.uid == uid then return k, e end
    end
    return nil
end

local function NameOf(entry)
    local id = entry and entry.spellIDs and entry.spellIDs[1] or nil
    if id and C_Spell and C_Spell.GetSpellName then
        local ok, name = pcall(C_Spell.GetSpellName, id)
        if ok and type(name) == "string" and not issecret(name) and name ~= "" then return "Debuff counter: " .. name end
    end
    return "Debuff counter"
end

local SetPreview

local function Register(uid, raw)
    if records[uid] then return end
    records[uid] = true
    local id = "debuffcount:" .. uid
    NS.Unlock.Register(id, {
        name = NameOf(raw),
        anchor = function()
            local slot, e = SlotOf(uid)
            if not slot then return nil end
            if Locked() then return frames[slot] and frames[slot].root end      -- (never set up in combat)
            local f = Ensure(slot)
            if not f then return nil end
            if not f.sig then                             -- (not synced yet: sized and placed here, once)
                Layout(f, e)
                if not f.attached then Place(f, slot, e) end
            end
            return f.root
        end,
        pos = function()
            local slot, e = SlotOf(uid)
            if not slot or not e then return nil end
            if type(e.pos) ~= "table" then
                -- unlock moves the table it is given in place: the default place becomes the entry's own at once
                local d = DefaultPos(slot, e)
                if not Locked() then
                    DC.SetField(uid, "pos", d)
                    local _, e2 = SlotOf(uid)
                    if e2 and type(e2.pos) == "table" then return e2.pos end
                end
                return d
            end
            return e.pos
        end,
        setPos = function(p)
            if type(p) == "table" then DC.SetField(uid, "pos", p) end
        end,
        defaultPos = function()
            local slot, e = SlotOf(uid)
            return DefaultPos(slot or 1, e)
        end,
        extent = function()
            local _, e = SlotOf(uid)
            local w, h = Geo(e)
            return w, h, "CENTER"
        end,
        -- (asked when unlock mode opens and refreshes: the previews follow it)
        shown = function()
            SetPreview(NS.Unlock.active == true)
            local slot = SlotOf(uid)
            if not slot then return false end
            local f = frames[slot]
            return not (f and f.attached)          -- (on a bar: no box of its own, it moves with its group)
        end,
        apply = function() F.Sync() end,
        options = function() NS.OpenOptions("debuffcounters") end,
    })
end

-- every saved entry of every spec of this profile (and the ones added since): a record each
local function RegisterAll()
    local m = NS.db and NS.db.debuffCounters
    if type(m) ~= "table" or issecret(m) or not (NS.Unlock and NS.Unlock.Register) then return end
    for _, list in pairs(m) do
        if type(list) == "table" and not issecret(list) then
            for _, raw in ipairs(list) do
                local uid = type(raw) == "table" and raw.uid
                if type(uid) == "string" and not issecret(uid) and uid:sub(1, 2) == "dc" and not uid:find("^dcx") then
                    Register(uid, raw)
                end
            end
        end
    end
end
F.RegisterAll = RegisterAll

----------------------------------------------------------------------------
-- Sync, the preview, the hooks
----------------------------------------------------------------------------

function F.Sync(combat)
    if not NS.db or not DC then return end
    combat = combat or Locked()
    if not combat then RegisterAll() end
    local slots = DC.Slots() or 0
    for slot = 1, math.max(slots, maxSlot) do
        SyncSlot(slot, slot <= slots and DC.SlotEntry(slot) or nil, combat)
    end
end

-- true while this entry's counter sits on a bar or icon (the options page greys the icon size then)
function F.IsAttached(uid)
    for slot = 1, DC and DC.Slots() or 0 do
        local e = DC.SlotEntry(slot)
        if e and e.uid == uid then
            local f = frames[slot]
            return f ~= nil and f.attached == true
        end
    end
    return false
end

-- for /ncdm dc: "strip", "pending" or "fallback: <why>"
function F.State(slot)
    local f = frames[slot]
    return f and f.state or "pending"
end

SetPreview = function(on)
    on = on == true
    if preview == on then return end
    preview = on
    F.Sync()
end

if DC and DC.OnChange then DC.OnChange(function() F.Sync() end) end
-- the slots were rebuilt (login, spec, an entry or the cap changed): the engine tells us, out of combat
if DC and DC.OnRefresh then DC.OnRefresh(function() F.Sync() end) end

-- a profile switch or an import: the chains are attached again, the places read again
NS.On("profileChanged", function()
    for _, f in pairs(frames) do
        f.attachedCell, f.stripOK, f.stripFailed, f.tries, f.sig = nil, false, false, 0, nil
    end
    F.Sync()
end)
-- an entry added, removed, moved or changed (the engine writes through NS.Edit / NS.Set: a flush follows)
NS.On("settingsChanged", function() F.Sync() end)
NS.On("refresh", function() SetPreview(NS.Unlock and NS.Unlock.active == true) end)
-- the bars were rebuilt (Render/BarsBuild.lua RebuildBody): out of combat find the displays again. In combat nothing may be
-- anchored: a counter whose bar now carries another config (a pooled frame bound again) is blanked until the fight ends; only
-- the out-of-combat re-resolve (PLAYER_REGEN_ENABLED -> F.Sync) clears the flag.
NS.On("displayRebuilt", function()
    if not Locked() then F.Sync() return end
    for _, f in pairs(frames) do
        if f.attached and f.attachObj and f.attachObj.cfg ~= f.attachCfg then
            f.blank = true
            ApplyAlpha(f)
        end
    end
end)
if NS.Unlock and NS.Unlock.OnExit then NS.Unlock.OnExit(function() SetPreview(false) end) end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "ADDON_LOADED", "PLAYER_ENTERING_WORLD", "PLAYER_SPECIALIZATION_CHANGED", "PLAYER_REGEN_DISABLED",
    "PLAYER_REGEN_ENABLED" }) do
    ev:RegisterEvent(e)
end
ev:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        -- the profile is loaded now (Core's handler ran first): the records exist before EllesmereUI registers its movers at login
        if arg1 == ADDON then
            ev:UnregisterEvent("ADDON_LOADED")
            local ok, err = pcall(RegisterAll)
            if not ok then NS.Error("debuff counter records", tostring(err)) end
        end
        return
    end
    F.Sync(event == "PLAYER_REGEN_DISABLED")
end)
