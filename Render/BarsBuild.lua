-- BarsBuild: how our bars and groups are styled, built and placed: looks, Bar:Style*, groups, layout, rebuild.
-- Owner: Stylist (Render). Load: core, after Render\Bars.lua (takes its helpers when it loads).
-- Must not: write NairodCDMDB, call protected API in combat, compare / compute with / index a secret.
-- (T-620) Moved out of Render/Bars.lua unchanged. Every Feed*, the bar driver, clocks and TickCache stay in Bars.lua.
local ADDON, NS = ...

local D = NS.Display
local BS = D.Shared
local Bar = D.Bar
local CreateBar, GroupFill, IdleShow, S, TimeFmt = BS.CreateBar, BS.GroupFill, BS.IdleShow, BS.S, BS.TimeFmt
local WHITE, issecret = BS.WHITE, BS.issecret

-- (T-756) The one load rule: is this entry's bar loaded (enabled, its talent condition met, its group live, and its group's kind
-- takes it: a text group shows cooldowns and items only, NS.KindTakes in Core/Data.lua)? Used by the build (o.loaded) and by
-- D.LoadChanged, which must agree, or a talent check would see "loaded changed" for ever and ask for a rebuild each time.
-- Settings only: no secret is read. NS.KindTakes may not be there yet (an older Data.lua): then every kind takes everything.
local function LoadedFor(cfg)
    local gid = NS.GroupOf(cfg)
    return cfg.enabled and NS.Talents.Pass(cfg) and NS.IsLiveGroup(gid) and (NS.KindTakes == nil or NS.KindTakes(gid, cfg)) or false
end

-- (T-508) What a group's style gives every bar of it, worked out once per group per rebuild (RebuildBody turns
-- lookOn on around its bind loop; the group's style cannot change meanwhile) instead of once per bar: sizes,
-- media paths, text layout, icon geometry. Outside a rebuild (restyle, preview, options) nothing is kept:
-- the same values are worked out into `scratch` for that one call. A preview's own style (styleOverride)
-- is never kept. Only plain numbers / strings / the saved layout table are stored, no widget is touched.
-- A bar's own differences (cfg.color, cfg.bigStacks, cfg.label, hideOwnCooldown ...) stay in the style code.
local lookOn, lookGen = false, 0
local looks, scratch = {}, {}
local function LookOf(o)
    if not lookOn or o.styleOverride then return scratch, false end
    local gid = o.gid
    local L = looks[gid]
    if not L then
        L = {}
        looks[gid] = L
    end
    return L, true
end

-- (T-514) The look's key: one string of every group value the skippable widget calls of a style read (sizes,
-- resolved media paths, colours, text layout entries), built once per group per rebuild / pre-style (only
-- when the look is kept). Two bars of one group with an equal key get the very same widget calls, so a bar
-- styled at ADDON_LOADED with this key needs none of them again. Any value that is not a plain one (a nested
-- table) prints as its address: a different key, so a full style: never a wrong skip.
local keyBuf, keyN = {}, 0
local preKeys = false                            -- (T-527) true from the pre-style until the first build has bound the bars (ClearPre)
-- (T-520) every piece is "name=value": a key that differs says which piece (Bar:CanSkip's reason counters)
local function KP(name, v)
    keyN = keyN + 1
    keyBuf[keyN] = name .. "=" .. tostring(v)
end
local function KColor(name, c)
    if type(c) == "table" then
        KP(name .. "1", c[1]); KP(name .. "2", c[2]); KP(name .. "3", c[3]); KP(name .. "4", c[4])
    else
        KP(name, c)
    end
end
local function KEntry(name, e)
    if type(e) ~= "table" then KP(name, e) return end
    local names = {}
    for k in pairs(e) do names[#names + 1] = k end
    table.sort(names, function(a, b) return tostring(a) < tostring(b) end)
    for _, k in ipairs(names) do
        local v = e[k]
        if type(v) == "table" then KColor(name .. "." .. tostring(k), v) else KP(name .. "." .. tostring(k), v) end
    end
end

-- the bars display of group style s, for bar o (its frame f gives the pixel size)
local function BarsLook(o, s, f)
    local L, keep = LookOf(o)
    if keep and L.barsGen == lookGen then return L end
    local W, h, _, b, px = NS.BarMetrics(s, f)
    L.W, L.h, L.b, L.px = W, h, b, px
    L.ih = math.max(px, h - 2 * b)
    L.tex = NS.Media.Fetch("statusbar", s.texture)
    L.bgTex = NS.Media.Fetch("statusbar", s.bgTexture)
    L.font = NS.Media.Fetch("font", s.font)
    L.outline = (s.outline ~= "") and s.outline or nil
    L.TL = NS.TextLayoutFor(s, "bars")            -- (T-776: the group's own layout, else the shared one)
    L.fr, L.fg, L.fb, L.fa = GroupFill(s)
    if keep then L.barsGen = lookGen end
    if keep and preKeys then                     -- (T-527) keys only while a pre-style is pending (ClearPre turns it off)
        keyN = 0
        KP("display", "bars"); KP("W", L.W); KP("h", L.h); KP("b", L.b); KP("px", L.px); KP("ih", L.ih)
        KP("tex", L.tex); KP("bgTex", L.bgTex); KP("font", L.font); KP("outline", L.outline)
        KColor("borderColor", s.borderColor); KColor("bgColor", s.bgColor)
        KP("showIcon", s.showIcon); KP("iconSide", s.iconSide); KP("reverseFill", s.reverseFill == true)
        KP("fontSize", s.fontSize); KP("nameSize", s.nameSize); KP("stackSize", s.stackSize); KP("width", s.width)
        KP("showTime", s.showTime)
        KEntry("TL.time", L.TL.time); KEntry("TL.stacks", L.TL.stacks); KEntry("TL.name", L.TL.name)
        L.key = table.concat(keyBuf, "|", 1, keyN)
    else
        L.key = nil
    end
    return L
end

-- the icons display of group style s, for bar o
local function IconsLook(o, s, f)
    local L, keep = LookOf(o)
    if keep and L.iconsGen == lookGen then return L end
    L.b = NS.IconBorder(s, f)
    L.iw, L.ih = NS.IconDims(s)
    L.c1, L.c2, L.c3, L.c4 = NS.IconCoords(s, L.iw, L.ih)
    L.fsz = NS.TimerSize(s, L.ih)                -- (T-664: the time size: its own, or a share of the icon height)
    L.nsz = NS.NameSize(s, "icons", L.fsz)       -- (T-776: the name's own size, else the time's)
    L.tsz, L.ssz = NS.IconTextSizes(s, o.gid, L.ih)
    L.entry, L.above = NS.StackEntry(o.gid)
    L.font = NS.Media.Fetch("font", s.font)
    L.outline = (s.outline ~= "") and s.outline or nil
    L.TL = NS.TextLayoutFor(s, "icons")
    if keep then L.iconsGen = lookGen end
    if keep and preKeys then
        keyN = 0
        KP("display", "icons"); KP("b", L.b); KP("iw", L.iw); KP("ih", L.ih)
        KP("c1", L.c1); KP("c2", L.c2); KP("c3", L.c3); KP("c4", L.c4)
        KP("fsz", L.fsz); KP("nsz", L.nsz); KP("tsz", L.tsz); KP("ssz", L.ssz)
        KP("above", L.above); KP("font", L.font); KP("outline", L.outline)
        KColor("borderColor", s.borderColor)
        KEntry("stackEntry", L.entry); KEntry("TL.time", L.TL.time); KEntry("TL.name", L.TL.name)
        L.key = table.concat(keyBuf, "|", 1, keyN)
    else
        L.key = nil
    end
    return L
end

-- (T-514) The styled-at-load shortcut. Bar:PreStyle (ADDON_LOADED, out of combat) styles a pre-made bar for the
-- group the predicted spec's bar list puts it in and records preGid / preKey (the look's key) / preBig (the
-- big stack count). Bar:Bind hands that over once (useFp) to the very next style, which skips the widget calls
-- only when the bar is bound to the same gid and the look's key is the same; anything else is a full style as
-- before. useFp is consumed by the first read, so no later restyle ever skips.
local skipCount = 0                              -- bars whose widget calls were skipped in this rebuild
-- (T-520) why bars were not skipped, counted during a logged rebuild (RebuildBody makes `why`, /ncdm perf load prints it):
-- nopre = bound with no pre-style, used = a second style call in the same bind found the shortcut already used,
-- gid = another group than the pre-style's, key = the look key differs (fields: the first differing piece's name)
local why
local NOFIELDS = {}                              -- (T-527) the shared empty `fields` of a rebuild where no key differed
local function FirstDiff(a, b)
    local ia, ib = a:gmatch("[^|]+"), b:gmatch("[^|]+")
    while true do
        local pa, pb = ia(), ib()
        if pa ~= pb then return ((pa or pb or "?"):match("^[^=]*")) end
        if not pa then return "?" end
    end
end
function Bar:CanSkip(L)
    -- useFp: true = a pre-style to check, false = the bind had none (counted as nopre in Bind), nil = already
    -- consumed by an earlier style call of this bind (counted as used), or no bind at all
    if self.useFp == nil then
        if why and self.inBind then why.used = why.used + 1 end
        return false
    end
    if self.useFp == false then return false end
    self.useFp = nil
    -- (an unbound pre-styled bar keeps preOn / preKey / preCfg until a bind takes it: its widgets were not touched
    -- since PreStyle, so a later rebuild may still skip for it, the key and gid being checked as ever)
    if self.preGid ~= self.gid then
        if why then why.gid = why.gid + 1 end
        return false
    end
    if not (L.key and self.preKey == L.key) then
        if why then
            why.key = why.key + 1
            -- (T-527) the piece-by-piece comparison and its table only exist once a key really differed
            local name = L.key and self.preKey and FirstDiff(self.preKey, L.key) or "(no key)"
            if why.fields == NOFIELDS then why.fields = {} end
            why.fields[name] = (why.fields[name] or 0) + 1
        end
        return false
    end
    skipCount = skipCount + 1
    return true
end

-- (T-527) After the first build has bound the bars the pre-style has done its job: no bar keeps its key, gid or big
-- flag, the key buffer is emptied, kept looks of groups that are gone are dropped (and the others lose their key
-- string), and no later rebuild builds keys (preKeys). A bar that is still unbound (a spare in the pool) is cleared
-- too: its pre-style belonged to this build's spec, and CanSkip answers "style fully" for a bar with no key.
-- Never called by a rebuild that bound nothing (the pre-styled bars stay for the one that does).
local function Unpre(o)
    o.preKey, o.preGid, o.preBig, o.preOn, o.preCfg = nil, nil, nil, nil, nil
end
local function ClearPre()
    if not preKeys then return end
    preKeys = false
    for _, o in ipairs(D.objs) do Unpre(o) end
    for _, o in ipairs(D.pool) do Unpre(o) end
    wipe(keyBuf)
    keyN = 0
    local groups = NS.db and NS.db.groups
    for gid, L in pairs(looks) do
        if not (D.groups[gid] and type(groups) == "table" and groups[gid]) then looks[gid] = nil else L.key = nil end
    end
end

function Bar:RecordPre(L, big)
    if self.preStyling and L.key then
        self.preGid, self.preKey, self.preBig, self.preOn = self.gid, L.key, big and true or false, true
    end
end

-- Media.SetFont with the font path already looked up (same fallbacks)
local function SetFontP(fs, path, size, outline)
    if fs:SetFont(path, size, outline) then return end
    if fs:SetFont(STANDARD_TEXT_FONT, size, outline) then return end
    fs:SetFontObject("GameFontHighlightSmall")
end

-- where a bar text sits: "ICON:" spots fall back to the bar when the icon is hidden
local function TextRegion(o, s, entry, stack)
    if stack and entry.pos == "AFTERNAME" then return o.name end      -- (T-666) the count hangs from the end of the name
    return (entry.pos or ""):find("^ICON:") and s.showIcon and o.icon or o.fill
end

-- Icon display: a square icon with the swipe over it, the time in the middle
-- and the stack count in a corner. The bar parts stay but are not seen.
function Bar:StyleIcon(s)
    local f, cfg = self.f, self.cfg
    self.stkWrap, self.nameRoom = false, nil     -- (T-666) only a bar's count may stand after the name, in brackets
    local L = IconsLook(self, s, f)              -- (T-508) the group's shared geometry / text sizes
    local b, iw, ih = L.b, L.iw, L.ih
    -- (T-514) skip: styled at ADDON_LOADED for this group with this key (Bar:CanSkip); the texts too when neither
    -- that pre-styled bar nor this one draws the big stack count
    local skip = self:CanSkip(L)
    local bigNow = (cfg and cfg.bigStacks) and true or false
    local skipText = skip and not bigNow and not self.preBig
    if not skip then
        self.border:SetThickness(b)
        f:SetSize(iw, ih)
    end
    if self.div then self.div:Hide() end
    local parent = f:GetParent()
    if parent then f:SetFrameLevel(parent:GetFrameLevel() + 1) end
    self.cd:SetFrameLevel(f:GetFrameLevel() + 1)
    self.text:SetFrameLevel(f:GetFrameLevel() + 3)

    self.border:SetShown(b > 0)
    if not skip then
        self.border:SetVertexColor(unpack(s.borderColor))
        self.icon:ClearAllPoints()
        self.icon:SetPoint("TOPLEFT", f, "TOPLEFT", b, -b)
        self.icon:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -b, b)
        self.icon:SetTexCoord(L.c1, L.c2, L.c3, L.c4)
    end
    self.icon:Show()
    self.fill:Hide()
    self.spark:Hide()

    if not skip then
        self.cd:ClearAllPoints()
        self.cd:SetAllPoints(self.icon)
    end
    -- hideOwnCooldown (buffSwipe.replace): our swipe and the widget's own numbers stay hidden
    self.cd:SetAlpha(self.hideOwnCooldown and 0 or 1)
    self.swipeOn = not self.hideOwnCooldown      -- (T-464) Bar:Swipe drives it only while it is drawn
    pcall(self.cd.SetDrawSwipe, self.cd, s.iconSwipe ~= false and not self.hideOwnCooldown)
    local aura = cfg and (cfg.source == "player" or cfg.source == "target" or cfg.source == "selfdebuff")
    pcall(self.cd.SetReverse, self.cd, (aura and s.buffSwipeReverse ~= false) and true or false)

    local fsz, fpath, fout = L.fsz, L.font, L.outline
    if not skipText then SetFontP(self.name, fpath, L.nsz, fout) end
    local TL = L.TL
    if cfg and cfg.bigStacks then
        self.time:ClearAllPoints()
        self.stk:ClearAllPoints()
        -- this aura's stacks matter most: the count big in the middle, the
        -- time small in the bottom-right corner
        local big = (s.bigStackSize and s.bigStackSize > 0) and s.bigStackSize or math.floor(math.min(iw, ih) * 0.5 + 0.5)
        SetFontP(self.stk, fpath, big, fout)
        SetFontP(self.time, fpath, math.max(8, math.floor(fsz * 0.85 + 0.5)), fout)
        self.stk:SetPoint("CENTER", self.icon, "CENTER", 0, 1)
        self.stk:SetJustifyH("CENTER")
        self.time:SetPoint("BOTTOMRIGHT", self.icon, "BOTTOMRIGHT", -1, 2)
        self.time:SetJustifyH("RIGHT")
        self.stk:Show()
    else
        if not skipText then
            -- (T-155: the drawn sizes follow where the count stands: a smaller time beside the
            -- count on an aura icon's border, a count that stays clear of the time inside the others)
            SetFontP(self.time, fpath, L.tsz, fout)
            SetFontP(self.stk, fpath, L.ssz, fout)
            D.PlaceText(self.time, self.icon, TL.time)
            -- above the icon (aura groups only: T-154, the others get the same corner inside the
            -- icon): on the outer frame, so the count's right edge is the border's
            D.PlaceText(self.stk, L.above and f or self.icon, L.entry)
        end
        self.stk:SetShown(s.showStacks)
    end
    self.time:SetShown(s.iconTimeText ~= false)
    -- icons show their name only if the text layout asks (fade, not hide: the
    -- game may drive it on aura buttons)
    if not skipText then
        D.PlaceText(self.name, self.icon, TL.name)
        self.name:SetWidth(0)
    end
    self.name:SetAlpha(TL.name.show and 1 or 0)
    if TL.name.show then
        self.name:Show()
        if cfg and cfg.label and cfg.label ~= "" then
            self.name:SetText(cfg.label)
        elseif self.ownName then
            self.name:SetText(self.ownName)   -- an aura button's name we write ourselves (Container/Buttons.lua)
        end
    end
    if self.ready then
        if self.textBound then self:UnbindText() end
        self.time:SetText("")
    end
    self:Grey(self.ready == false)
    -- the greyed copy under a "show while missing" aura
    self:RecordPre(L, bigNow)
    self:ApplyGrey()
end

function Bar:Style()
    self:StyleNow()
    self:TickCache()
end

function Bar:StyleNow()
    local s, f, cfg = S(self), self.f, self.cfg
    -- (T-756) a text group draws its lines in Render/BarsText.lua; a pooled bar that was a text line first gets its changes back
    if s.display == "text" then
        self:StyleText(s)
        return
    end
    if self.textStyled then self:UnstyleText() end
    if s.display == "resources" then
        self:StyleResource(s)
        return
    end
    self:HidePips()
    self.border:SetAlpha(1)
    self.time:Show()
    if s.display == "icons" then
        self:StyleIcon(s)
        return
    end
    self.fill:Show()
    self.cd:SetAlpha(0)
    self.swipeOn = false
    self.icon:SetDesaturated(false)
    self.name:SetAlpha(1)
    -- whole pixels: borders, the icon and the fill line up exactly
    local L = BarsLook(self, s, f)               -- (T-508) the group's shared sizes / media / text layout
    local W, h, b, ih = L.W, L.h, L.b, L.ih
    -- (T-514) skip: this bar was styled at ADDON_LOADED (Bar:PreStyle) for this group with this very key, and
    -- nothing of it changed since: sizes, anchors, textures and fonts are as the calls below would leave them
    local skip = self:CanSkip(L)
    -- (the time's justification: the line below, then PlaceText's own in the geometry; a skip keeps PlaceText's)
    if not skip then self.time:SetJustifyH("RIGHT") end
    if self.ready then
        if self.textBound then self:UnbindText() end
        self.time:SetText("Ready")
    end
    local parent = f:GetParent()
    if not skip then
        f:SetSize(W, h)
        if parent then f:SetFrameLevel(parent:GetFrameLevel() + 1) end
        self.fill:SetFrameLevel(f:GetFrameLevel() + 1)
        self.text:SetFrameLevel(f:GetFrameLevel() + 3)
        self.border:SetThickness(b)
        self.border:SetVertexColor(unpack(s.borderColor))
    elseif parent then
        f:SetFrameLevel(parent:GetFrameLevel() + 1)      -- (a SetParent in between: cheap, kept)
        self.fill:SetFrameLevel(f:GetFrameLevel() + 1)
        self.text:SetFrameLevel(f:GetFrameLevel() + 3)
    end
    self.border:SetShown(b > 0)

    if s.showIcon then self.icon:Show() else self.icon:Hide() end
    if not skip then self:StyleBarsGeometry(s, L) end
    if cfg.customColor and cfg.color then        -- the bar's own colour wins over the group's
        self.fill:SetStatusBarColor(unpack(cfg.color))
    else
        self.fill:SetStatusBarColor(L.fr, L.fg, L.fb, L.fa)
    end
    self.spark:SetShown(s.spark and self.active == true)
    self.time:SetShown(s.showTime)
    self.stk:SetShown(s.showStacks)
    self.name:SetShown(s.showName)
    if cfg.label and cfg.label ~= "" then
        self.name:SetText(cfg.label)
    elseif self.ownName then
        self.name:SetText(self.ownName)       -- an aura button's name we write ourselves (Container/Buttons.lua)
    end
    self:FitName()                            -- (T-666) the name's width follows its text when the count stands after it
    self:RecordPre(L)
    self:ApplyGrey()
end

-- (T-514) the widget calls of a bars-display style that depend only on the group's style (and so were done at
-- ADDON_LOADED for a bar that is bound to the same group with the same key, Bar:CanSkip)
function Bar:StyleBarsGeometry(s, L)
    local f = self.f
    local b, ih = L.b, L.ih
    self.icon:ClearAllPoints()
    self.fill:ClearAllPoints()
    if s.showIcon then
        self.icon:SetSize(ih, ih)
        self.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        if s.iconSide == "RIGHT" then
            self.icon:SetPoint("TOPRIGHT", f, "TOPRIGHT", -b, -b)
            self.fill:SetPoint("TOPLEFT", f, "TOPLEFT", b, -b)
            self.fill:SetPoint("BOTTOMRIGHT", self.icon, "BOTTOMLEFT", -b, 0)
        else
            self.icon:SetPoint("TOPLEFT", f, "TOPLEFT", b, -b)
            self.fill:SetPoint("TOPLEFT", self.icon, "TOPRIGHT", b, 0)
            self.fill:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -b, b)
        end
    else
        self.fill:SetPoint("TOPLEFT", f, "TOPLEFT", b, -b)
        self.fill:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -b, b)
    end

    -- the line between the icon and the bar (the border is only an outline)
    if s.showIcon and b > 0 then
        self.div = self.div or f:CreateTexture(nil, "BORDER")
        self.div:SetColorTexture(1, 1, 1, 1)
        self.div:SetVertexColor(unpack(s.borderColor))
        self.div:ClearAllPoints()
        if s.iconSide == "RIGHT" then
            self.div:SetPoint("TOPLEFT", self.icon, "TOPLEFT", -b, 0)
            self.div:SetPoint("BOTTOMRIGHT", self.icon, "BOTTOMLEFT", 0, 0)
        else
            self.div:SetPoint("TOPLEFT", self.icon, "TOPRIGHT", 0, 0)
            self.div:SetPoint("BOTTOMRIGHT", self.icon, "BOTTOMRIGHT", b, 0)
        end
        self.div:Show()
    elseif self.div then
        self.div:Hide()
    end

    self.fill:SetStatusBarTexture(L.tex)
    self.fill:SetReverseFill(s.reverseFill == true)
    self.bg:SetTexture(L.bgTex)
    self.bg:SetVertexColor(unpack(s.bgColor))

    self.spark:ClearAllPoints()
    self.spark:SetSize(math.max(8, ih * 0.6), ih * 2.2)
    self.spark:SetPoint("CENTER", self.fill:GetStatusBarTexture(), s.reverseFill and "LEFT" or "RIGHT", 0, 0)

    SetFontP(self.name, L.font, NS.NameSize(s, "bars"), L.outline)
    SetFontP(self.time, L.font, s.fontSize, L.outline)
    SetFontP(self.stk, L.font, s.stackSize, L.outline)

    -- the global bar text layout; "ICON:" spots fall back to the bar when the
    -- icon is hidden
    local TL = L.TL
    D.PlaceText(self.time, TextRegion(self, s, TL.time), TL.time)
    D.PlaceText(self.stk, TextRegion(self, s, TL.stacks, true), TL.stacks)
    D.PlaceText(self.name, TextRegion(self, s, TL.name), TL.name)
    -- a long name stops short of the bar's end rather than running over it
    local room = math.max(20, s.width - (s.showIcon and ih or 0) - (s.showTime and 44 or 10))
    -- (T-666) the count after the name: the name takes only its text's width (up to what it has room for, less
    -- the count's own), so the count's start follows the text's end; the brackets are the feed's (FeedText)
    local after = TL.stacks.pos == "AFTERNAME"
    self.stkWrap = after
    if after then
        self.nameRoom = math.max(20, room - (s.showStacks and math.ceil((s.stackSize or 12) * 2.2 + 4) or 0))
        self:FitName()
    else
        self.nameRoom = nil
        self.name:SetWidth(room)
    end
end

-- (T-666) With the count after the name, the name FontString is as wide as its text (at most nameRoom), so
-- the count anchored to its right edge starts where the text ends. The name is always a plain string of ours
-- (the aura's label or name, never a game value), so its width is a plain number; guarded all the same.
function Bar:FitName()
    if self.textStyled and self.tl then return self:FitTextName() end   -- (T-765) a text line: Render/BarsText.lua
    local room = self.nameRoom
    if not room then return end
    local fs = self.name
    local w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()
    if issecret(w) or type(w) ~= "number" or w ~= w or w <= 0 then
        fs:SetWidth(room)
    else
        fs:SetWidth(math.min(room, math.ceil(w) + 1))
    end
end

-- (T-469) The feeds kept for a half that was not drawn (T-464) belong to the cfg that was fed: a pooled bar
-- bound to another one starts without them (Bind styles it before its first FeedIdle, and TickCache would
-- feed the old cooldown again). swipeOn is not reset: every style sets it before TickCache reads it.
function Bar:ResetKept()
    self.fillStale = nil
    self.lfDur, self.lfStart, self.lfLen, self.lfRate = nil, nil, nil, nil
    self.swStale = nil
    self.swDur, self.swStart, self.swLen, self.swRate = nil, nil, nil, nil
    -- (T-481 / T-483) the cooldown rate state: the last plain rate and the text mode
    self.ratePlain = nil
    self.textMode = nil
    self.bindMod = nil                           -- (T-489) the applied time modifier: set again on the next bind
end

-- (T-499) the bind bars split for /ncdm perf load: a table while a logged rebuild runs (RebuildBody), else nil
local bindT
-- (T-514) ADDON_LOADED, out of combat (D.PreMake): style a still-unbound pre-made bar for cfg (a bar of the
-- predicted spec's saved list) in group gid, from the saved group style only. Not a bind: no icon, no state, no
-- source; the bar stays hidden, in D.pool. Resource displays are left alone (their style is never skipped).
-- Returns true when the bar now holds a key (Bar:RecordPre) for the build to compare.
function Bar:PreStyle(cfg, gid)
    self.cfg, self.gid = cfg, gid
    self.preOn, self.preKey = nil, nil
    self.f:SetParent(D.Group(gid).anchor)
    local s = S(self)
    local done = false
    if s.display == "bars" or s.display == "icons" then
        self.preStyling = true
        local ok, err = pcall(self.StyleNow, self)
        self.preStyling = nil
        done = ok and self.preKey ~= nil and self.preOn == true
        if not ok then NS.Error("pre-style", err) end
    end
    if not done then self.preOn = nil end
    self.preCfg = done and cfg or nil            -- (T-520) the build takes this bar for this very cfg (RebuildBody)
    self.f:Hide()
    self.cfg, self.gid = nil, nil
    return done
end

function Bar:Bind(cfg)
    local bt = bindT
    local t0 = bt and debugprofilestop()
    self:ResetKept()
    self.cfg = cfg
    self.gid = NS.GroupOf(cfg)
    self.active = nil
    self.swapped = nil
    self.f:SetParent(D.Group(self.gid).anchor)
    self.f:Show()
    local t1 = bt and debugprofilestop()
    self.icon:SetTexture(D.IconOf(cfg))
    self.stk:SetAlpha(1)
    local t2 = bt and debugprofilestop()
    self.useFp = self.preOn == true              -- (T-514) the one style that may use the pre-style's key
    if why and not self.useFp then why.nopre = why.nopre + 1 end
    self.preOn, self.preCfg = nil, nil
    self.inBind = true
    self:StyleNow()                              -- (Bar:Style, in its two parts so each can be timed)
    self.inBind = nil
    self.useFp = nil
    local t3 = bt and debugprofilestop()
    self:TickCache()
    local t4 = bt and debugprofilestop()
    self.name:SetText((cfg.label and cfg.label ~= "") and cfg.label or cfg.name or "")
    self:FitName()
    self:FeedIdle()
    if bt then
        local t5 = debugprofilestop()
        bt.icon, bt.look, bt.cache, bt.idle = bt.icon + (t2 - t1), bt.look + (t3 - t2), bt.cache + (t4 - t3), bt.idle + (t5 - t4)
        bt.style = bt.style + (t4 - t2)
        bt.bindRest = bt.bindRest + (t1 - t0)
    end
end

----------------------------------------------------------------------------
-- Preview bars for the options window: real Bar objects (same look, same
-- code) parented to the preview, fed sample timers there, never part of the
-- display, its sources or its layout.
----------------------------------------------------------------------------

function D.NewPreviewBar(parent)
    local o = CreateBar(true)
    o.preview = true
    o.f:SetParent(parent)
    return o
end

-- cfg: the aura to draw; gid: the group whose look it takes
function Bar:BindPreview(cfg, gid)
    self:ResetKept()
    self.cfg = cfg
    self.gid = gid
    self.alwaysShow = nil
    self.active = nil
    self.swapped = nil
    self.ready = nil
    self.f:Show()
    self.icon:SetTexture(D.IconOf(cfg))
    self.stk:SetAlpha(1)
    self:Style()
    self.name:SetText((cfg.label and cfg.label ~= "") and cfg.label or cfg.name or "")
    self:FitName()
    self:FeedIdle()
end

-- (T-475) /ncdm debug: one line per running cooldown or item bar, from our own plain fields only (the clock
-- kind, the paths, the flags, and for a clock with plain times the remaining time they give). Nothing is
-- read from a duration object.

-- (T-481) the option "cooldown time follows the rate" changed (Settings step "cdrate", out of combat): the
-- cooldown and item bars are fed again so each one picks up the new text mode
function D.RefreshCdRate()
    if NS.Cooldowns and NS.Cooldowns.UpdateAll then
        local ok, err = pcall(NS.Cooldowns.UpdateAll)
        if not ok then NS.Error("bars cdrate cooldowns", err) end
    end
    if NS.Items and NS.Items.UpdateAll then
        local ok, err = pcall(NS.Items.UpdateAll)
        if not ok then NS.Error("bars cdrate items", err) end
    end
end

-- (T-534) the bar clock lines of /ncdm debug (T-475) moved to the diagnostics part (Debug/Report.lua); they read D.objs,
-- and D.RateOn, which stays here.

function Bar:Release()
    self.lyMode = nil
    self:ResetKept()
    self:StopClock()
    self.f:Hide()
    self.cfg = nil
    self.active = nil
    self.swapped = nil
end

----------------------------------------------------------------------------
-- Groups
----------------------------------------------------------------------------

local function SavePosition(gid)
    local G = D.groups[gid]
    local g = NS.Group(gid)
    if not (G and g) then return end
    local x, y = G.anchor:GetCenter()
    local ux, uy = UIParent:GetCenter()
    local k = G.anchor:GetEffectiveScale() / UIParent:GetEffectiveScale()
    g.pos = { point = "CENTER", x = math.floor(x * k - ux + 0.5), y = math.floor(y * k - uy + 0.5) }
    D.ApplyPositions()
end

-- A group's anchor and mover, made the first time the group is used and
-- kept for the session (a deleted group's frames just hide).
function D.Group(gid)
    local G = D.groups[gid]
    if G then return G end
    local anchor = CreateFrame("Frame", "NairodCDMAnchor_" .. gid, UIParent)
    anchor:SetMovable(true)
    anchor:SetClampedToScreen(true)
    anchor:SetFrameStrata("MEDIUM")
    anchor:SetSize(200, 20)

    local mover = CreateFrame("Frame", nil, anchor, "BackdropTemplate")
    mover:SetAllPoints()
    mover:SetFrameLevel(anchor:GetFrameLevel() + 20)
    mover:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    mover:SetBackdropColor(0.1, 0.6, 1, 0.25)
    mover:SetBackdropBorderColor(0.3, 0.8, 1, 1)
    local label = mover:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("BOTTOM", mover, "TOP", 0, 3)
    mover:EnableMouse(true)
    mover:RegisterForDrag("LeftButton")
    mover:SetScript("OnDragStart", function() anchor:StartMoving() end)
    mover:SetScript("OnDragStop", function()
        anchor:StopMovingOrSizing()
        SavePosition(gid)
    end)
    mover:SetScript("OnMouseUp", function(_, button)
        if button == "RightButton" then D.SetLocked(true) end
    end)
    mover:Hide()

    -- the whole group's rectangle, named for /fstack and other addons
    -- (NairodCDM_Group_g3): what other groups and frames anchor to
    local box = CreateFrame("Frame", "NairodCDM_Group_" .. gid, UIParent)
    box:SetSize(1, 1)
    G = { id = gid, anchor = anchor, mover = mover, label = label, box = box }
    D.groups[gid] = G
    return G
end

-- a group of the spec being played (other specs' groups are kept, not shown)
local function Live(gid) return NS.IsLiveGroup(gid) end

-- While D.Rebuild runs, layouts and group placements are only marked (every
-- bar's first SetActive would run a full layout); the rebuild runs one at its
-- end (D.Rebuild / ReleaseLayout). hold counts nested rebuilds; the marks say
-- what is owed: a layout, and whether it must place the groups too.
local hold, layoutDue, placeDue = 0, false, false

-- light = true: only who takes a slot (bars starting / ending); the groups are
-- not placed again. Anything else (style, position, scale, preview, containers,
-- a rebuild) asks for the full layout, which also places the groups.
--
-- (T-388) A light layout asked for outside a rebuild waits for the next OnUpdate of one frame (lightFrame)
-- and runs once there, so many bars starting or ending in one frame cost one layout. WoW runs the
-- OnUpdate scripts after the frame's events and before it draws. `now` (a rebuild's end) runs it at once;
-- the full layout always does. lightDue / lightFull say what the waiting layout owes.
local lightDue, lightFull, layoutBusy = false, false, false
local placedT, slotsT, listPool = {}, {}, {}      -- (reused by every layout: emptied with wipe, never new tables)
local lightFrame = CreateFrame("Frame")
D.lightFrame = lightFrame                        -- (T-411: /ncdm perf)
lightFrame:SetScript("OnUpdate", nil)
local function FlushLight()
    lightFrame:SetScript("OnUpdate", nil)
    if not lightDue then return end
    local full = lightFull
    lightDue, lightFull = false, false
    D.Layout(not full, true)
end

local function LayoutBody(light)
    lightDue, lightFull = false, false           -- (this layout does what was owed)
    -- first who takes a slot in each group (centred icon rows need the count),
    -- then where each one goes
    local placed, slots = placedT, slotsT
    wipe(placed)
    wipe(slots)
    for _, o in ipairs(D.objs) do
        local s = S(o)
        local show
        if o.resource then
            -- empty segments stay up; the game fills them while the aura is up
            show = o.loaded
            -- (T-451) what it draws doesn't depend on who is active: a light layout (a bar starting or
            -- ending) skips it; the full layout of a rebuild, restyle or preview draws it
            if not light then o:ResourceSample() end
        elseif o.viaContainer then
            -- the game's aura container shows these; ours are preview stand-ins
            show = o.loaded and D.preview
        else
            show = IdleShow(o, s, o.active)
        end
        o.f:SetShown(show)
        if D.groups[o.gid] and (show or not s.collapse) then
            local list = placed[o.gid]
            if not list then
                list = listPool[o.gid]
                if not list then list = {} listPool[o.gid] = list end
                wipe(list)
                placed[o.gid] = list
            end
            list[#list + 1] = o
        end
    end
    for gid, list in pairs(placed) do
        local G = D.groups[gid]
        local s = NS.StyleOf(gid)
        -- (T-451) a light layout leaves a bar where it is when its anchor is the same as the last one
        -- written (the plain fields lyMode / lyA / lyP / lyX / lyY of the bar: the mode, the anchor frame,
        -- the point and the two offsets). A full layout (rebuild, restyle, preview, a move) always
        -- anchors again, and Bar:TickCache / Release forget the key too.
        local icons, n = s.display == "icons", #list
        local barStep
        if not icons then
            local _, H, gap = NS.BarMetrics(s, G.anchor)        -- (the same for every bar of the group)
            barStep = H + gap
        end
        for slot0, o in ipairs(list) do
            local slot = slot0 - 1
            local f = o.f
            if icons then
                local x, y, point = D.IconCell(s, slot, n, gid)
                -- a centred shared row: the icons hang from the point the row
                -- starts at (Container/Apply.lua); a refused anchor ends the shared
                -- row of this group
                -- (not in the preview: its stand-ins wrap at perRow around the
                -- middle like the mover box, and the real auras must not move them)
                local H, hv, step
                if not D.preview then H, hv, step = NS.Containers.RowStart(gid) end
                local done = false
                if H then
                    local ox = slot * step
                    if light and o.lyMode == "row" and o.lyA == H and o.lyP == hv and o.lyX == ox then
                        done = true
                    else
                        f:ClearAllPoints()
                        done = pcall(f.SetPoint, f, hv .. "LEFT", H, hv, ox, 0)
                        if done then
                            o.lyMode, o.lyA, o.lyP, o.lyX, o.lyY = "row", H, hv, ox, 0
                        else
                            NS.Containers.RowFailed(gid, "own icon anchor refused")
                            o.lyMode = nil
                        end
                    end
                end
                if not done then
                    if light and o.lyMode == "cell" and o.lyA == G.anchor and o.lyP == point
                        and o.lyX == x and o.lyY == y then
                        -- (unchanged)
                    else
                        f:ClearAllPoints()
                        f:SetPoint(point, G.anchor, point, x, y)
                        o.lyMode, o.lyA, o.lyP, o.lyX, o.lyY = "cell", G.anchor, point, x, y
                    end
                end
            else
                local point, oy = "TOP", -slot * barStep
                if s.grow == "UP" then point, oy = "BOTTOM", slot * barStep end
                if not (light and o.lyMode == "bar" and o.lyA == G.anchor and o.lyP == point and o.lyY == oy) then
                    f:ClearAllPoints()
                    f:SetPoint(point, G.anchor, point, 0, oy)
                    o.lyMode, o.lyA, o.lyP, o.lyX, o.lyY = "bar", G.anchor, point, 0, oy
                end
            end
        end
        slots[gid] = n
    end
    if NS.Containers.ok then
        for gid in pairs(D.groups) do
            NS.Containers.Place(gid, slots[gid] or 0, not D.preview and Live(gid))
        end
    end
    -- the group boxes follow their content
    if not light then D.PlaceGroups() end
end

function D.Layout(light, now)
    if hold > 0 then
        layoutDue = true
        if not light then placeDue = true end
        return
    end
    if layoutBusy or (light and not now) then
        -- already running (not re-entrant), or a light one that may wait for the frame's flush
        lightDue = true
        if not light then lightFull = true end
        lightFrame:SetScript("OnUpdate", FlushLight)
        return
    end
    layoutBusy = true
    local ok, err = pcall(LayoutBody, light)
    layoutBusy = false                           -- (also after an error: the next layout must run)
    if not ok then error(err, 0) end
end

-- Sub-pixel alignment. Icon and bar sizes are whole screen pixels, but where a
-- group sits is not: a saved offset is whole UI units (a pixel is ~0.8 of one),
-- and a centred row has its edges on half pixels when its width is odd. Where an
-- edge falls on a pixel tie, a button's border line and its icon (an exact
-- pixel further in) can round in opposite directions and leave a 1 px gap.
-- So the group's reference point (the corner the icons / bars hang from) is
-- moved, at runtime only, to a quarter of a pixel past a pixel line, on both
-- axes. Everything hanging from it is a whole number of pixels away, so every
-- edge then sits at .25 or .75: a quarter pixel from any tie, whether the game
-- rounds to nearest or down. Returns the shift in UI units of the anchor.
local SNAP_FRAC = 0.25
local function PlainNum(v) return type(v) == "number" and not (issecretvalue and issecretvalue(v)) end
local function GetEdges(ref)                     -- (T-451: one function, not a closure per call)
    return ref:GetLeft(), ref:GetRight(), ref:GetTop(), ref:GetBottom()
end
local function Need(v, px)
    local d = SNAP_FRAC - (v / px) % 1
    d = (d - math.floor(d + 0.5)) * px
    return math.abs(d) < px * 0.001 and 0 or d
end
local function SubPixelShift(ref, corner)
    local ok, l, r, t, b = pcall(GetEdges, ref)
    -- not laid out yet, or secret (anchored to a frame whose position is secret): leave it
    if not (ok and PlainNum(l) and PlainNum(r) and PlainNum(t) and PlainNum(b)) then return 0, 0 end
    local px = NS.PixelSize(ref)
    if not (PlainNum(px) and px > 0) then return 0, 0 end
    -- the point the icons hang from: a corner, a side's middle, or the middle of an edge
    local x = corner:find("LEFT", 1, true) and l or (corner:find("RIGHT", 1, true) and r or (l + r) / 2)
    local y = corner:find("TOP", 1, true) and t or (corner:find("BOTTOM", 1, true) and b or (t + b) / 2)
    return Need(x, px), Need(y, px)
end

-- Size a group's box to what the group covers, and tie box and anchor
-- together. Two ways a group can be positioned:
--   pos.box: the box is placed (its point = the whole group's point), the
--            anchor (first bar / icon) hangs in the box's corner;
--   older positions: the anchor is placed, the box hangs from it.
-- The saved position is never changed: every call starts from it again, then
-- adds the sub-pixel shift (SubPixelShift) to the placed frame.
function D.PlaceGroup(gid)
    local G, g = D.groups[gid], Live(gid) and NS.Group(gid)
    if not G then return end
    G.box:SetShown(g and true or false)
    if not g then return end
    local w, h, corner = NS.Unlock.Extent(gid)
    if corner == "" then corner = "TOP" end
    G.box:SetSize(math.max(1, w), math.max(1, h))
    local placed
    if g.pos and g.pos.box then
        placed = G.box
        NS.Unlock.ApplyPos(G.box, g.pos)
        G.anchor:ClearAllPoints()
        G.anchor:SetPoint(corner, G.box, corner, 0, 0)
    else
        placed = G.anchor
        NS.Unlock.ApplyPos(G.anchor, g.pos)
        G.box:ClearAllPoints()
        G.box:SetPoint(corner, G.anchor, corner, 0, 0)
    end
    local dx, dy = SubPixelShift(G.anchor, corner)
    if dx ~= 0 or dy ~= 0 then NS.Unlock.ApplyPos(placed, g.pos, dx, dy) end
end

-- How many group-to-group hops separate a group from the screen or a game frame.
-- A chain through a resource / cast bar ("group:res:...", not a group here) stops
-- the count there; the placement that follows once those bars are final
-- (Castbars' CB.ApplyPositions calls D.PlaceGroups) measures from settled parents.
local function Depth(gid)
    local n, g = 0, NS.Group(gid)
    while g and g.pos and type(g.pos.relTo) == "string" and n < 8 do
        local other = g.pos.relTo:match("^group:(.+)$")
        if not other then break end
        n = n + 1
        g = NS.Group(other)
    end
    return n
end

-- Place every group, the ones hanging from another group after it, so the
-- sub-pixel shift of a group is measured from where its parent finally is.
function D.PlaceGroups()
    if hold > 0 then placeDue = true return end   -- a rebuild runs: placed once at its end
    local list = {}
    for gid in pairs(D.groups) do list[#list + 1] = gid end
    local depth = {}
    for _, gid in ipairs(list) do depth[gid] = Depth(gid) end
    table.sort(list, function(a, b)
        if depth[a] ~= depth[b] then return depth[a] < depth[b] end
        return tostring(a) < tostring(b)
    end)
    for _, gid in ipairs(list) do D.PlaceGroup(gid) end
end

-- Where icon number `slot` (from 0) of `total` in a group sits: rows of
-- `perRow` icons growing left or right from the anchor's corner, or centred
-- on the anchor (each row centred on its own count); more rows grow up or down.
function D.IconCell(s, slot, total, gid)
    local per = math.max(1, s.perRow or 8)
    if NS.IconColumns(s) then
        -- columns: down / up / centred within a column, new columns right or left
        local iw, ih = NS.IconDims(s)
        local gap = NS.IconGap(s)
        local stepX, stepY = iw + gap, ih + gap + NS.StackRoom(s, nil, gid)
        local k, line = slot % per, math.floor(slot / per)
        local right = s.growH ~= "LEFT"
        -- (T-774) a matched width: some gaps are one pixel wider, so the columns cover the anchor exactly
        local x = (right and 1 or -1) * (line * stepX + NS.IconGapSum(s, line, math.ceil((total or per) / per)))
        local h = right and "LEFT" or "RIGHT"
        if s.growV == "CENTER" then
            local inCol = math.min(per, (total or per) - line * per)
            -- (T-668) a centred line's start is a whole number of screen pixels (half a step may be a half pixel)
            return x, NS.SnapPx((inCol - 1) / 2 * stepY, NS.PixelSize(UIParent)) - k * stepY, h
        end
        local down = s.growV ~= "UP"
        return x, (down and -1 or 1) * k * stepY, (down and "TOP" or "BOTTOM") .. h
    end
    local iw, ih = NS.IconDims(s)
    local gap = NS.IconGap(s)
    local stepX, stepY = iw + gap, ih + gap + NS.StackRoom(s, nil, gid)
    local col, row = slot % per, math.floor(slot / per)
    local down = s.growV ~= "UP"
    local y = (down and -1 or 1) * row * stepY
    local v = down and "TOP" or "BOTTOM"
    -- (T-774) a matched width: some gaps are one pixel wider, so the row covers the anchor exactly
    local across = math.min(per, total or per)
    if s.growH == "CENTER" then
        local inRow = math.min(per, (total or per) - row * per)
        local span = (inRow - 1) * stepX + NS.IconGapSum(s, inRow - 1, across)
        return col * stepX + NS.IconGapSum(s, col, across) - NS.SnapPx(span / 2, NS.PixelSize(UIParent)), y, v
    end
    local right = s.growH ~= "LEFT"
    return (right and 1 or -1) * (col * stepX + NS.IconGapSum(s, col, across)), y, v .. (right and "LEFT" or "RIGHT")
end

-- Styles a set of bar widgets that isn't one of our Bar objects (the bars
-- built inside the game's aura buttons, Container/Buttons.lua). parts.gid names its group.
function D.StyleParts(parts)
    -- they get the Bar methods (the icon display calls a few of them)
    if getmetatable(parts) ~= Bar then setmetatable(parts, Bar) end
    parts:Style()
end

function D.ApplyPositions()
    for gid, G in pairs(D.groups) do
        local g = Live(gid) and NS.Group(gid)
        G.anchor:SetShown(g and true or false)
        G.mover:Hide()          -- unlock mode (Unlock.lua) draws the movers now
    end
    D.PlaceGroups()
    -- resource bars may hang from a group
    NS.Resources.ApplyPositions()
end

-- rebuilding (only RebuildBody says so): the bars were styled by Bind a moment
-- ago and the overlays are restyled by ApplyOverlays right after, so those two
-- are left out; any other caller restyles everything. The aura buttons skip
-- themselves while unchanged (Container/Buttons.lua).
function D.StyleAll(rebuilding)
    for gid, G in pairs(D.groups) do
        local g = Live(gid) and NS.Group(gid)
        if g then
            if g.style.display == "icons" then
                G.anchor:SetSize(NS.IconDims(g.style))
            else
                local W, H = NS.BarMetrics(g.style, G.anchor)
                G.anchor:SetSize(W, H)
            end
            G.label:SetText(("%s: drag to move, right-click to lock"):format(g.name))
        end
    end
    for _, o in ipairs(D.objs) do
        if not (rebuilding == true and o.freshStyled) then o:Style() end
        o.freshStyled = nil
    end
    if NS.Containers.ok then
        NS.Containers.StyleAll()
        if rebuilding ~= true then NS.Containers.StyleOverlays() end
    end
    D.Layout()
end

-- Rebuild every bar from the current spec's list and hand each to its source.
----------------------------------------------------------------------------
-- "Grey out the icon when": per item conditions (cfg.greyIf), checked a few
-- times a second for bars that use them. Only for bars our own code draws
-- (cooldowns, items, summons, Cooldown Manager copies): the game's aura
-- buttons can't be changed by addon code in combat. Every answer used here
-- is readable in combat (SpellDocumentation / ItemDocumentation, 12.2).
----------------------------------------------------------------------------

D.GREY_IF = {
    { "cooldown", "On cooldown (no charges left)" },
    { "unusable", "Not usable (any reason)" },
    { "power", "Not enough resources" },
    { "range", "Target out of range" },
    { "noTarget", "No enemy target" },
    { "noCombat", "Out of combat" },
}
local OWN_DRAWN = { cooldown = true, item = true, totem = true }
function D.CanGrey(cfg) return cfg ~= nil and OWN_DRAWN[cfg.source] == true end

local function Plain(v) if issecret(v) then return nil end return v end
local function Try(fn, ...)
    if not fn then return nil end
    local ok, a, b = pcall(fn, ...)
    if not ok then return nil end
    return Plain(a), Plain(b)
end

local function CondSpell(cfg)
    local id = cfg.castID or cfg.spellID or (cfg.spellIDs and cfg.spellIDs[1])
    if type(id) ~= "number" then return nil end
    local o = Try(C_Spell.GetOverrideSpell, id)
    return type(o) == "number" and o or id
end

-- (T-451) "On cooldown" from what Cooldowns already knows (its plain state per bar: "cooldown" / "ready",
-- fed by the cooldown events and the sweep), so the 0.15 s check makes no read of its own. Returns true /
-- false, or nil when Cooldowns can't say and the read below stays as before: a bar it doesn't track (an
-- item, a summon), one not answered yet, a charges bar (its "cooldown" means a charge is recharging, not
-- none left), a swap, a spell with an override or extra IDs (more than one candidate), and a cooldown
-- whose plain end is unknown (secret length) or has come (the sweep may not have run yet).
local function CooldownState(o)
    local C = NS.Cooldowns
    if not (o and C and C.state and o.cfg and o.cfg.source == "cooldown") then return nil end
    if o.cdCharges or o.swapGate or o.swapped or o.charges then return nil end
    local list = o.cdList
    if not (list and #list == 1) then return nil end
    local st = C.state[o]
    if st == "ready" then return false end
    if st == "cooldown" then
        local e = o.cdEnd
        if type(e) == "number" and GetTime() < e then return true end
    end
    return nil
end

local function Unmet(cfg, key, o)
    if key == "cooldown" then
        local known = CooldownState(o)
        if known ~= nil then return known end
    end
    local item = cfg.source == "item" and NS.Items.ItemOf(cfg) or nil
    local spell = not item and CondSpell(cfg) or nil
    if key == "noTarget" then
        return not (UnitExists("target") and UnitCanAttack("player", "target") and not UnitIsDead("target"))
    elseif key == "noCombat" then
        return not UnitAffectingCombat("player")
    elseif key == "cooldown" then
        if item then
            local start, dur = Try(C_Container and C_Container.GetItemCooldown, item)
            return type(dur) == "number" and dur > 1.5 and type(start) == "number" and start > 0
        elseif spell then
            local info = Try(C_Spell.GetSpellCooldown, spell)
            if type(info) ~= "table" then return false end
            return Plain(info.isActive) == true and Plain(info.isOnGCD) ~= true
        end
    elseif key == "unusable" or key == "power" then
        local usable, noPower
        if item then usable, noPower = Try(C_Item.IsUsableItem, item)
        elseif spell then usable, noPower = Try(C_Spell.IsSpellUsable, spell) end
        if key == "power" then return noPower == true end
        return usable == false
    elseif key == "range" then
        if not UnitExists("target") then return false end
        local r
        if item then r = Try(C_Item.IsItemInRange, item, "target")
        elseif spell then r = Try(C_Spell.IsSpellInRange, spell, "target") end
        return r == false
    end
    return false
end

-- (T-428) The check runs from a wake-up every 0.15 s only while some bar uses a grey-if key (D.condAny,
-- worked out by every D.CheckConditions); with none, nothing runs. D.CheckConditions is called after a
-- rebuild and by the options toggle, so a change is seen at once and arms or stops the wake-up.
local condWake
local function CondWake()
    if not condWake then condWake = NS.NewWake("conditions", function(now) D.CondTick(now) end) end
    return condWake
end

function D.CheckConditions()
    local any = false
    for _, o in ipairs(D.objs) do
        local cfg, grey = o.cfg, false
        if cfg and cfg.greyIf and D.CanGrey(cfg) and not o.resource then
            for key, on in pairs(cfg.greyIf) do
                if on then
                    any = true
                    if Unmet(cfg, key, o) then grey = true break end
                end
            end
        end
        if grey ~= (o.condGrey == true) then
            o.condGrey = grey
            o:ApplyGrey()
        end
    end
    local was = D.condAny == true
    D.condAny = any
    if any and not was then
        CondWake():At(GetTime() + 0.15)
    elseif was and not any and condWake then
        condWake:Stop()
    end
end

-- the wake-up's function: arm the next one first (an error below must not end the chain), then check
function D.CondTick(now)
    if D.condAny then CondWake():At(now + 0.15) end
    if NS.db then D.CheckConditions() end
end

D.condFrame = CreateFrame("Frame")               -- (T-411: /ncdm perf; no script any more, the wake-up runs the check)

-- /ncdm perf asks the game's profiler for a snapshot at each step of a rebuild
-- (C_AddOnProfiler.AddMeasuredCallEvent records only inside a MeasureCall and
-- does nothing otherwise)
local AddMark = C_AddOnProfiler and C_AddOnProfiler.AddMeasuredCallEvent
-- (T-488) /ncdm perf load's rebuild log: the first RLOG_MAX calls of D.Rebuild this session (the load ones and
-- the next ones), each with its cause, cold (no bar made yet) or warm, combat, the frame, the total ms and heap
-- KB, and ms / KB per step (the steps Mark names). Nothing is kept or timed once the log is full.
local RLOG_MAX = 14
D.rlog = {}
local rlogCur, rlogT, rlogH                      -- the open record, its last step's time and heap
local function Mark(name)
    if AddMark then AddMark(name) end
    local r = rlogCur
    if r then
        local t, h = debugprofilestop(), collectgarbage("count")
        local n = #r.sName + 1
        r.sName[n], r.sMs[n], r.sKB[n] = name, t - rlogT, h - rlogH
        rlogT, rlogH = t, h
    end
end
local function RlogNew(why)
    -- (T-501) cold = the first build (bar frames may come pre-made from D.pool: "made new" in the split says)
    local r = { why = why, cold = not D.built and #D.objs == 0, gt = GetTime(), frame = NS.LoadFrameNo and NS.LoadFrameNo() or 0,
        combat = InCombatLockdown() and true or false, sName = {}, sMs = {}, sKB = {} }
    D.rlog[#D.rlog + 1] = r
    return r
end
local function RlogClose(r, result)
    if not r or rlogCur ~= r then return end
    rlogCur = nil
    bindT = nil                                  -- (T-499) never left on by an error inside the bind loop
    local t, h = debugprofilestop(), collectgarbage("count")
    if #r.sName > 0 then
        local n = #r.sName + 1
        r.sName[n], r.sMs[n], r.sKB[n] = "tail", t - rlogT, h - rlogH
    end
    r.ms, r.kb, r.result = t - r.t0, h - r.h0, result
end
local function RlogOpen(why)
    -- (D.Rebuild is not re-entrant: a record still open was left by an error outside its xpcall)
    if rlogCur then RlogClose(rlogCur, "stopped by an error") end
    if #D.rlog >= RLOG_MAX then return nil end
    if not why then
        -- no cause given: the first caller outside this file (debugstack: plain text, diagnostics only)
        local s = debugstack and debugstack(2, 6, 0)
        local at
        if type(s) == "string" then
            for loc in s:gmatch("([%w_]+%.lua:%d+)") do
                -- (T-501: the load window's timing wrapper lives in Probe.lua: not a caller either)
                if not loc:find("^Bars%.lua") and not loc:find("^Probe%.lua") then at = loc break end
            end
        end
        why = (at and at:find("^Talents%.lua") and "talents") or ("other: " .. (at or "?"))
    end
    local r = RlogNew(why)
    r.t0, r.h0 = debugprofilestop(), collectgarbage("count")
    rlogT, rlogH = r.t0, r.h0
    rlogCur = r
    return r
end
-- (T-488, L1) a login / reload PLAYER_ENTERING_WORLD that kept the first build (Core.lua): one line in the log
function D.LogSkip(why, ms, kb)
    if #D.rlog >= RLOG_MAX then return end
    local r = RlogNew(why)
    r.ms, r.kb, r.result = ms, kb, "kept the build: positions, layout, refresh"
end
-- (T-488, L1) the load fingerprint's parts that are not plain fields: the active talent config (a plain number,
-- else nil) and how many media LibSharedMedia knows (all kinds; 0 without the library)
function D.TalentConfigID()
    local CT = C_ClassTalents
    if not (CT and CT.GetActiveConfigID) then return nil end
    local ok, id = pcall(CT.GetActiveConfigID)
    if ok and not issecret(id) and type(id) == "number" then return id end
    return nil
end
function D.MediaCount()
    local lib = LibStub and LibStub("LibSharedMedia-3.0", true)
    local mt = lib and lib.MediaTable
    if type(mt) ~= "table" then return 0 end
    local n = 0
    for _, t in pairs(mt) do
        if type(t) == "table" then
            for _ in pairs(t) do n = n + 1 end
        end
    end
    return n
end

-- The bars and groups are made here with the layout held (see D.Layout): every
-- step below only marks it, D.Rebuild runs it once afterwards.

-- A debuff on me goes to the game's container only when the game never hides any of
-- its spell IDs (the container refuses spell-ID filters on other harmful auras, in or out
-- of combat); the others use the lookup (Auras.lua), which works out of combat.
local function AllVisibleInCombat(cfg)
    local ids = cfg.spellIDs
    if type(ids) ~= "table" or #ids == 0 then ids = { cfg.spellID } end
    if #ids == 0 or ids[1] == nil then return false end
    for _, id in ipairs(ids) do
        if NS.Auras.VisibleInCombat(id) ~= true then return false end
    end
    return true
end

-- (T-854) What a debuff counter (Render/DebuffCountFrame.lua) can sit on: our own live displays of the current spec. Out of combat
-- only (the same lock as the counters: the engine's flag or InCombatLockdown). A display drawn by the game's aura containers
-- (viaContainer) is not offered: which button holds which aura is secret data in combat. A display is matched by its plain
-- config only: cfg.spellIDs / cfg.spellID, and cfg.buffSwipe.ids when that swipe watches my debuff on the target.
local function CounterLocked()
    local K = NS.DebuffCount
    return (K and K.Locked and K.Locked()) or InCombatLockdown()
end

local function CounterEligible(o)
    return o.loaded and not o.viaContainer and not o.resource and not o.preview and o.f ~= nil and type(o.cfg) == "table"
end

local function CounterIDs(cfg)
    local set = {}
    local ids = cfg.spellIDs
    if type(ids) ~= "table" then ids = { cfg.spellID } end
    for _, id in ipairs(ids) do if type(id) == "number" then set[id] = true end end
    local bs = cfg.buffSwipe
    if type(bs) == "table" and bs.unit == "target" and type(bs.ids) == "table" then
        for _, id in ipairs(bs.ids) do if type(id) == "number" then set[id] = true end end
    end
    return set
end

-- -> { { gid, spell, label }, ... } for the counter's spell IDs ({} while locked)
function D.CounterTargets(spellIDs)
    local out = {}
    if CounterLocked() or type(spellIDs) ~= "table" then return out end
    local seen = {}
    for _, o in ipairs(D.objs) do
        if o.gid and CounterEligible(o) then
            local set = CounterIDs(o.cfg)
            for _, id in ipairs(spellIDs) do
                local key = tostring(o.gid) .. ":" .. tostring(id)
                if set[id] and not seen[key] then
                    seen[key] = true
                    local style = NS.StyleOf(o.gid)
                    local g = NS.Group(o.gid)
                    local label = o.cfg.label or o.cfg.name
                    if type(label) ~= "string" then label = "Spell " .. tostring(id) end
                    out[#out + 1] = { gid = o.gid, spell = id, label = label,
                        kind = (style and style.display == "icons") and "icon" or "bar", group = g and g.name or tostring(o.gid) }
                    break
                end
            end
        end
    end
    return out
end

-- -> the first eligible display of group `gid` that tracks `spell`, else nil (nil while locked)
function D.CounterTarget(gid, spell)
    if CounterLocked() or gid == nil or type(spell) ~= "number" then return nil end
    for _, o in ipairs(D.objs) do
        if o.gid == gid and CounterEligible(o) and CounterIDs(o.cfg)[spell] then return o end
    end
    return nil
end

local function RebuildBody()
    for _, o in ipairs(D.objs) do
        o:Release()
        D.pool[#D.pool + 1] = o
    end
    wipe(D.objs)
    NS.Auras.Clear()
    NS.Cooldowns.Clear()
    NS.Totems.Clear()
    NS.Items.Clear()
    -- target / player bars go to the game's aura container when it's there,
    -- one container per group and unit
    local useContainer = NS.Containers.Ready()
    local lists = {}
    -- (T-499) a logged rebuild splits its bind bars step (bindT, read by Bar:Bind; /ncdm perf load prints it)
    local bt = rlogCur and { n = 0, made = 0, create = 0, icon = 0, style = 0, look = 0, cache = 0, idle = 0, bindRest = 0,
        load = 0, add = 0, rest = 0, scan = NS.Talents and NS.Talents.cache == nil }
    if bt then rlogCur.bind = bt end
    bindT = bt
    lookGen, lookOn = lookGen + 1, true          -- (T-508) group looks kept for this bind loop (BarsLook / IconsLook)
    skipCount = 0                                -- (T-514) bars of this loop that skipped their widget calls
    why = bt and { nopre = 0, used = 0, gid = 0, key = 0, fields = NOFIELDS } or nil     -- (T-520) the reasons, for the count line
    if bt then bt.why = why end
    local loopT0 = bt and debugprofilestop()
    local barList = NS.BarList()
    -- (T-520) a pre-styled frame goes to the bar it was styled for (matched by its cfg, not by its place in the pool),
    -- so a different order of the list than the saved one at ADDON_LOADED costs nothing; every other bar takes an
    -- unclaimed frame (a claimed one waits for its own cfg)
    local claimed
    for _, o in ipairs(D.pool) do
        if o.preCfg then claimed = claimed or {}; claimed[o.preCfg] = o end
    end
    local inList
    if claimed then
        inList = {}
        for _, cfg in ipairs(barList) do inList[cfg] = true end
    end
    for _, cfg in ipairs(barList) do
        local tA = bt and debugprofilestop()
        local o = claimed and claimed[cfg]
        if o then
            claimed[cfg] = nil
            for i = #D.pool, 1, -1 do
                if D.pool[i] == o then table.remove(D.pool, i) break end
            end
        else
            for i = #D.pool, 1, -1 do
                local p = D.pool[i]
                if not (p.preCfg and inList and inList[p.preCfg] and claimed and claimed[p.preCfg] == p) then
                    o = table.remove(D.pool, i)
                    break
                end
            end
        end
        if not o then
            o = CreateBar()
            if bt then bt.made = bt.made + 1 end
        end
        if bt then bt.n, bt.create = bt.n + 1, bt.create + (debugprofilestop() - tA) end
        D.objs[#D.objs + 1] = o
        o.viaContainer = nil
        o.resource = NS.StyleOf(NS.GroupOf(cfg)).display == "resources" or nil
        -- a charge spell's bar in a resource group: its segments are fed by
        -- Cooldowns.lua (the charges), not by the aura container
        o.charges = (o.resource and cfg.charges == true and cfg.source == "cooldown") or nil
        -- a buff / debuff shown greyed while missing: our own copy stays up,
        -- the game's live aura is laid over it (Container/Overlays.lua, "full" overlay)
        o.alwaysShow = not o.resource and useContainer and cfg.showMissing == true
            and (cfg.source == "player" or cfg.source == "target") or nil
        -- a cooldown icon whose gold swipe watches my debuff on the target: grey base icon
        -- (a setting, read here once; the overlay shows the full-colour copy)
        -- buffSwipe.replace: the icon shows only my debuff, so it is grey while the debuff
        -- is missing (replace implies grey) and our own cooldown swipe and cooldown time are
        -- hidden (o.hideOwnCooldown). Both are settings read here, never aura state.
        -- The charge count is kept: it counts the spell's charges, not its cooldown.
        local bsw = (cfg.source == "cooldown" and not o.resource and type(cfg.buffSwipe) == "table"
            and cfg.buffSwipe.unit == "target") and cfg.buffSwipe or nil
        o.hideOwnCooldown = (bsw and bsw.replace == true) or nil
        o.staticGrey = (bsw and (bsw.grey == true or bsw.replace == true)) or nil
        -- one broken bar is reported but never stops the rest from being made
        -- Bind styles the bar once; D.StyleAll(true) then leaves it alone
        o.freshStyled = xpcall(o.Bind, geterrorhandler(), o, cfg) or nil
        local tL = bt and debugprofilestop()
        -- enabled, and its talent condition (if any) met
        o.loaded = LoadedFor(cfg)
        local tS = bt and debugprofilestop()
        if bt then bt.load = bt.load + (tS - tL) end
        if o.loaded and o.resource then
            -- filled by the aura container's segment slots (overlays below); a charge
            -- spell's segments by Cooldowns.lua
            if o.charges then NS.Cooldowns.Add(o) end
        elseif o.loaded then
            if cfg.source == "cooldown" then
                NS.Cooldowns.Add(o)
            elseif cfg.source == "totem" then
                NS.Totems.Add(o)
            elseif cfg.source == "item" then
                NS.Items.Add(o)
            elseif o.alwaysShow then
                -- shown by its overlay, not by a container group or a lookup
            elseif useContainer and (cfg.source == "player" or cfg.source == "target"
                or (cfg.source == "selfdebuff" and AllVisibleInCombat(cfg))) then
                o.viaContainer = true
                local gid = NS.GroupOf(cfg)
                lists[gid] = lists[gid] or { player = {}, target = {} }
                -- a debuff on me goes in the player list (Container/Buttons.lua tells it by cfg.source)
                local list = lists[gid][cfg.source == "selfdebuff" and "player" or cfg.source]
                list[#list + 1] = cfg
            else
                NS.Auras.Add(o)
            end
        end
        if bt then bt.add = bt.add + (debugprofilestop() - tS) end
    end
    lookOn = false
    why = nil
    if #D.objs > 0 then ClearPre() end           -- (T-527) the bars are bound: the pre-style keys are no longer needed
    if bt then
        bt.skipped, bt.preStyled = skipCount, D.preStyled or 0        -- (T-514) "styled at load / skipped in build"
        bt.refreshed = D.preRefreshed or 0       -- (T-520) bars styled again before the build (scale changed after ADDON_LOADED)
        D.preStyled, D.preRefreshed = nil, nil   -- (the first build only; a later one shows 0)
        bindT = nil
        -- rest: the loop's own work outside the timed parts (pool, flags, Bind's group / parent / show)
        bt.rest = (debugprofilestop() - loopT0) - bt.create - bt.style - bt.icon - bt.idle - bt.load - bt.add
    end
    Mark("bind bars")
    if useContainer and not NS.Containers.Apply(lists) then
        -- the container refused: these bars fall back to direct lookups
        for _, o in ipairs(D.objs) do
            if o.viaContainer then
                o.viaContainer = nil
                NS.Auras.Add(o)
            end
        end
        NS.Print("Blizzard's aura container is unavailable (" .. tostring(NS.Containers.why) .. "); debuffs only show out of combat.")
    end
    Mark("containers")
    D.StyleAll(true)
    Mark("style")
    -- auras laid over our bars by the game: another aura's stacks, the live
    -- aura over a greyed copy, a glow while some aura is up
    if useContainer then
        local overlays = {}
        local function Unit(u) return u == "target" and "target" or "player" end
        for _, o in ipairs(D.objs) do
            local c = o.loaded and o.cfg
            if c and o.resource then
                if not o.charges then
                    local ids = c.spellIDs or { c.spellID }
                    local n = o.pipCount or NS.MaxStacks(c)
                    for i = 1, n do
                        overlays[#overlays + 1] = { kind = "pip", bar = o, unit = c.source == "target" and "target" or "player",
                            ids = ids, mine = c.mineOnly ~= false, cfg = c, pip = i, n = n }
                    end
                end
            elseif c then
                local sa = c.stackAura
                if sa and sa.ids and #sa.ids > 0 then
                    overlays[#overlays + 1] = { kind = "stacks", bar = o, unit = Unit(sa.unit), ids = sa.ids, cfg = c }
                end
                if o.alwaysShow then
                    overlays[#overlays + 1] = { kind = "full", bar = o, unit = c.source, ids = c.spellIDs or { c.spellID },
                        mine = c.mineOnly ~= false, cfg = c }
                end
                -- a cooldown icon: pale gold swipe and border while the spell's buff is on you
                local bs = c.buffSwipe
                if c.source == "cooldown" and bs and bs.ids and #bs.ids > 0 and o.icon then
                    local onTarget = bs.unit == "target"
                    overlays[#overlays + 1] = { kind = "buffswipe", bar = o, unit = onTarget and "target" or "player",
                        ids = bs.ids, mine = onTarget or nil, cfg = c }
                end
                local g = c.glowAura
                if g and g.ids and #g.ids > 0 and not o.viaContainer then
                    overlays[#overlays + 1] = { kind = "glow", bar = o, unit = Unit(g.unit), ids = g.ids, cfg = c }
                end
            end
        end
        NS.Containers.ApplyOverlays(overlays)
    end
    Mark("overlays")
    NS.Mirror.ApplyHide()
    NS.Auras.UpdateAll()
    NS.Cooldowns.UpdateAll()
    NS.Totems.Sync()
    NS.Items.UpdateAll()
    D.UpdatePreview()
    Mark("sources")
    NS.Fire("displayRebuilt")            -- (T-854) the bars are bound and styled: the debuff counters re-find their display
end

-- Ends a hold. The outermost one runs what was marked: one layout (a light one
-- only if nothing asked for the full one), or just the group placement.
-- Returns true when no rebuild is running any more.
local function ReleaseLayout()
    if hold > 0 then hold = hold - 1 end
    if hold > 0 then return false end
    local layout, place = layoutDue, placeDue
    layoutDue, placeDue = false, false
    if layout then D.Layout(not place, true) elseif place then D.PlaceGroups() end
    return true
end

function D.Rebuild()
    local why = D.rebuildWhy                     -- (T-488) the caller's cause for the log, used once
    D.rebuildWhy = nil
    local r = RlogOpen(why)
    -- early in the login the game may not know the spec yet: wait for it,
    -- or a phantom "spec 0" would take over the groups
    if not D.ready or not NS.SpecReady() then
        RlogClose(r, not D.ready and "not built: the display waits (D.Init not run yet)" or "not built: the spec is not known yet")
        return
    end
    -- (T-492) before the login / reload PLAYER_ENTERING_WORLD, also wait for the game's spec data: at a login's
    -- ADDON_LOADED the spec index may not be the character's yet, the build was for the wrong spec and the
    -- PLAYER_ENTERING_WORLD rebuilt it (the load peak). Built at the first event after it is initialized
    -- (D.SpecWait below, Core.lua's COOLDOWN_VIEWER_DATA_LOADED); from that PLAYER_ENTERING_WORLD on
    -- (D.loadPewDone) the plain rule alone, as before, so the bars are always built by then
    -- The active talent config too: a build without it reads no talent (bars with a talent condition stay
    -- unloaded) and the PLAYER_ENTERING_WORLD would rebuild for that as well.
    if not D.loadPewDone and not (NS.SpecInitialized() and D.TalentConfigID()) then
        RlogClose(r, "not built: waits for the game's spec data (" .. (NS.SpecInitialized() and "initialized" or "NOT initialized")
            .. ", spec " .. tostring(NS.SpecKey()) .. " for now, talent config " .. (D.TalentConfigID() and "known" or "unknown") .. ")")
        D.SpecWait(true)
        return
    end
    -- (T-492) the first build before that PLAYER_ENTERING_WORLD reads the talents fresh (a scan made before the
    -- game's data was there is dropped)
    if not D.built and not D.loadPewDone and NS.Talents then NS.Talents.cache = nil end
    -- (T-527) pre-styled bars still pending: decide about the scale now, before this build binds them (see
    -- D.PreStyleRefresh: the decision at PLAYER_LOGIN may not have come yet; one already made is not repeated)
    if not D.built and preKeys then
        local okR, errR = pcall(D.PreStyleRefresh, "build")
        if not okR then NS.Error("pre-style refresh", errR) end
    end
    D.built = true
    D.builtSpecInit = NS.SpecInitialized()       -- (T-492) for /ncdm perf load when the spec differs at PEW
    -- (T-453) what this build was made for (plain: the spec key and the profile table), so a zone-in can tell
    -- whether a rebuild would change anything (Core.lua); builtOk below: the body ran without an error
    D.builtSpec, D.builtDb, D.builtOk = NS.SpecKey(), NS.db, false
    for _, gid in ipairs(NS.GroupIDs()) do D.Group(gid) end
    Mark("group frames")                         -- (T-501) the positions step split: the group frames, then placing
    D.ApplyPositions()      -- before the hold: resource bars hanging from a group need it placed
    Mark("positions")

    hold = hold + 1
    -- whatever fails in the body is reported (/ncdm debug and the error handler)
    -- and the hold is released below all the same: a stuck hold would stop
    -- every layout for good
    local ok, err = xpcall(RebuildBody, function(e)
        NS.Error("rebuild", e)
        return geterrorhandler()(e)
    end)
    lookOn = false                               -- (T-508) whatever the body did, no kept look outlives the rebuild
    local done = ReleaseLayout()
    D.builtOk = ok and true or false             -- (T-453)
    -- (T-514) the spec this build ran for, when the game's spec data was initialized: the next login's pre-make guess
    if ok and D.builtSpecInit then
        NS.SaveLastSpec(D.builtSpec)
        -- (T-522) the screen scale this build ran under: the next login's pre-style guess. (T-566) Only the session's
        -- first initialized build saves it (the load build, the one the pre-styled bars are made for): a later
        -- build or PEW + 3 s may see another addon's later scale, which the next load's build does not see yet.
        if not D.scaleSaved then
            local sv = NS.SaveLastScale()
            if sv then
                D.scaleSaved = true
                if NS.LoadMark then NS.LoadMark(("screen scale saved for the next load: %.4f (at this build)"):format(sv)) end
            end
        end
    end
    Mark("final layout")
    -- (T-488, L1) the rest of the load fingerprint (Core.lua LoadBuildValid), only until the login / reload
    -- PLAYER_ENTERING_WORLD has looked at it
    D.builtDone, D.builtWhy = (ok and done) and true or false, why
    if not D.loadPewDone then
        local K = NS.Containers
        D.builtContainer = (K and K.ok) == true
        D.builtTalentCfg = D.TalentConfigID()
        D.builtMedia = D.MediaCount()
    end
    -- (T-428) a state shows at once, not 0.15 s later; also arms or stops the conditions wake-up
    local okC, errC = pcall(D.CheckConditions)
    if not okC then NS.Error("conditions", errC) end
    if not (ok and done) then
        RlogClose(r, ok and "built (layout still held)" or "built with an error")
        return
    end
    -- these read the finished layout (group boxes and their sizes)
    -- groups added / removed while unlocked get / lose their mover
    if NS.Unlock.active then NS.Unlock.Refresh() end
    -- groups matching their anchor's width re-fit (their aura count may have changed)
    NS.Unlock.QueueSync()
    RlogClose(r, "built")
end

-- Whether a talent change flips any bar's load condition, or changes the number of
-- segments of a loaded resource bar whose maximum follows a rule (Infusion of Light
-- has 2 with its talent, else the game's number: R.HandMax, NS.MaxStacks). Nothing
-- secret is read: the rule answers a plain number out of combat.
function D.LoadChanged()
    for _, o in ipairs(D.objs) do
        local c = o.cfg
        if c and c.talent and LoadedFor(c) ~= o.loaded then return true end
        if c and o.loaded and o.resource and o.pipCount and (c.maxRule or c.charges) and NS.MaxStacks(c) ~= o.pipCount then return true end
    end
    return false
end

-- Preview: every enabled idle bar plays a sample timer while the options are
-- open or the groups are unlocked; live bars keep their real timers.
local previewDriver = CreateFrame("Frame")
local function PreviewTick()
    local t = GetTime()
    for i, o in ipairs(D.objs) do
        if not o.active then
            local len = 8 + (i - 1) * 3
            local left = len - (t % len)
            o.fill:SetMinMaxValues(0, len)
            o.fill:SetValue(left)
            if o.textBound then o:UnbindText() end
            NS.SetTimeText(o.time, TimeFmt(S(o)), left)
        end
    end
end

function D.UpdatePreview()
    local want = NS.optionsShown or not NS.db.locked
        -- the welcome window's last step shows the result with sample timers
        or NS.previewWanted or false
    NS.Castbars.SetPreview(want)
    if NS.Resources.forceShow ~= want then
        NS.Resources.forceShow = want
        NS.Resources.QueueLayout()
    end
    if want ~= D.preview then
        D.preview = want
        previewDriver:SetScript("OnUpdate", want and PreviewTick or nil)
        if not want then
            for _, o in ipairs(D.objs) do
                if not o.active then
                    o.fill:SetMinMaxValues(0, 1)
                    o.fill:SetValue(0)
                    if o.textBound then o:UnbindText() end
                    o.time:SetText("")
                end
            end
        end
    end
    D.Layout()
end

function D.SetLocked(on)
    if on then NS.Unlock.Exit() else NS.Unlock.Enter() end
    D.UpdatePreview()
    NS.Fire("refresh")
end

-- A spell's look changed (talent, proc, pet, spec): re-read the icons of
-- the bars that follow theirs, once per frame however many events came.
local iconsQueued
function D.RefreshIcons()
    iconsQueued = nil
    for _, o in ipairs(D.objs) do
        if o.cfg and D.Follows(o.cfg) then o.icon:SetTexture(D.IconOf(o.cfg)) end
    end
end
local iconEvents = CreateFrame("Frame")
for _, ev in ipairs({ "SPELL_UPDATE_ICON", "COOLDOWN_VIEWER_SPELL_OVERRIDE_UPDATED", "SPELLS_CHANGED",
    "PLAYER_TALENT_UPDATE", "TRAIT_CONFIG_UPDATED" }) do
    local ok, err = pcall(iconEvents.RegisterEvent, iconEvents, ev)   -- an event this client lacks is skipped
    if not ok then NS.Error("bars icon event", err) end
end
-- only the player's own: other units' pets and specs (raids) don't change our icons
for _, ev in ipairs({ "PLAYER_SPECIALIZATION_CHANGED", "UNIT_PET" }) do
    local ok, err = pcall(iconEvents.RegisterUnitEvent, iconEvents, ev, "player")
    if not ok then NS.Error("bars icon unit event", err) end
end
function D.OnIconEvent(_, ev, unit)              -- (T-428: through the table, so /ncdm perf can time it)
    if ev == "UNIT_PET" and unit ~= "player" then return end
    if iconsQueued or not D.built then return end
    iconsQueued = true
    C_Timer.After(0, D.RefreshIcons)
end
iconEvents:SetScript("OnEvent", function(...) D.OnIconEvent(...) end)

-- (T-492) While a build waits for the game's spec data (D.Rebuild, before the login / reload
-- PLAYER_ENTERING_WORLD), the events that come with or after it try once more: the first one that finds it
-- initialized, out of combat, builds (in combat lockdown it keeps waiting). Off once built, or at that
-- PLAYER_ENTERING_WORLD (Core.lua rebuilds there when nothing is built, as before).
-- SPELLS_CHANGED comes often later: the frame is off long before (one test, no table, while it is on).
local specWaitFrame = CreateFrame("Frame")
local SPEC_WAIT_EVENTS = { "PLAYER_LOGIN", "SPELLS_CHANGED", "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED",
    "TRAIT_CONFIG_UPDATED" }
function D.SpecWait(on)
    if on == (D.specWaiting == true) then return end
    D.specWaiting = on and true or nil
    for _, e in ipairs(SPEC_WAIT_EVENTS) do
        if on then
            if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(e) then specWaitFrame:RegisterEvent(e) end
        else
            specWaitFrame:UnregisterEvent(e)
        end
    end
end
specWaitFrame:SetScript("OnEvent", function(_, event)
    if D.built or D.loadPewDone or not D.ready then D.SpecWait(false) return end
    local init, cfg = NS.SpecInitialized(), D.TalentConfigID()
    -- (at most 6 timeline marks: SPELLS_CHANGED may come many times and the timeline has 48)
    D.specWaitMarks = (D.specWaitMarks or 0) + 1
    if NS.LoadMark and (D.specWaitMarks <= 6 or (init and cfg)) then
        NS.LoadMark("spec wait " .. event .. ": " .. (init and "initialized" or "not yet") .. ", spec " .. tostring(NS.SpecKey())
            .. ", talent config " .. (cfg and "known" or "unknown"))
    end
    if not (init and cfg) or InCombatLockdown() then return end
    D.SpecWait(false)
    D.rebuildWhy = "spec data ready (" .. event .. ")"
    D.Rebuild()
end)

-- (T-501) Makes the bar frames (CreateBar: the frame, its textures, font strings, status bar and cooldown, all
-- plain, hidden) into D.pool at ADDON_LOADED, where the game does not count the time; D.Rebuild takes them from
-- the pool. How many: the most bars any of this character's class's specs lists in the profile (each list entry
-- gets one bar object), capped; never more than the saved setup asks for. Only before the first build, out of
-- combat. Returns how many were made.
local PREMAKE_MAX = 80
function D.PreMake()
    if InCombatLockdown() or D.built or #D.objs > 0 then return 0 end
    local db = NS.db
    local specs = type(db) == "table" and rawget(db, "specs")
    local classID = select(3, UnitClass("player"))
    if type(specs) ~= "table" or type(classID) ~= "number" then return 0 end
    local okK, key = pcall(NS.SpecKey)
    if not okK then NS.Error("bars premake speckey", key) end
    -- (T-514) while the game's spec data is not initialized its spec index may be another spec's (a login:
    -- the T-492 wrong guess): the key the last build of THIS character ran with is the better guess; none
    -- saved (a first login), or not this class's: the game's, as before
    local predicted = okK and NS.SpecInitialized()      -- (T-527) a spec we trust: initialized data, or the saved key below
    if okK and not predicted then
        local last = NS.LastSpec and NS.LastSpec()
        local ln = tonumber(last)
        if type(last) == "string" and ln and math.floor(ln / 10) == classID and type(rawget(specs, last)) == "table" then
            key, predicted = last, true
        end
    end
    D.premadeSpec = okK and key or nil
    local sd = okK and rawget(specs, key)
    local most = 0
    -- (T-527) with a predicted spec, only its bar count (the spare frames of the other specs' longer lists were live
    -- memory for nothing): a spec switch or an options change that needs more makes them in RebuildBody (CreateBar),
    -- as ever; in combat that is a one-off hitch (frame creation is allowed there). No prediction: the longest list
    -- of the class, as before.
    -- (T-535) bar counts through NS.SpecBarCount: the live list's, or a packed list's saved count (no unpack, no data made)
    local pn = predicted and type(sd) == "table" and NS.SpecBarCount(key)
    if type(pn) == "number" then
        most = pn
    else
        for tag, spd in pairs(specs) do
            local n = tonumber(tag)
            if n and math.floor(n / 10) == classID and type(spd) == "table" then
                local bars = rawget(spd, "bars")
                local nb = type(bars) == "table" and #bars or NS.SpecBarCount(tag)
                if type(nb) == "number" and nb > most then most = nb end
            end
        end
    end
    if most > PREMAKE_MAX then most = PREMAKE_MAX end
    local made = 0
    for _ = #D.pool + 1, most do
        local o = CreateBar()
        o.f:Hide()                               -- (shown by Bar:Bind)
        D.pool[#D.pool + 1] = o
        made = made + 1
    end
    D.premade = made
    -- (T-508) the group frames too (D.Group: the anchor, its mover and the box, all named by group id, so not
    -- poolable: made for their ids). The groups of the spec the game says now, as the profile lists them
    -- (read only: NS.SpecData would make data); the login build's D.Group calls then find them. A spec that
    -- turns out another one, or a group made later, is made by D.Group in the rebuild as before.
    local madeG = 0
    local order = type(sd) == "table" and rawget(sd, "groupOrder")
    local groups = rawget(db, "groups")
    if type(order) == "table" and type(groups) == "table" then
        for _, gid in ipairs(order) do
            if type(gid) == "string" and groups[gid] and not D.groups[gid] then
                D.Group(gid)
                madeG = madeG + 1
            end
        end
    end
    D.premadeGroups = madeG
    -- (T-514) style the pre-made bars for that spec's saved list now, from the saved group styles only (Bar:PreStyle):
    -- bar i of the list is the i-th the build takes from the pool's end. Whatever the build finds different
    -- (another group, a changed style, another spec) it styles in full, as before.
    local styled = 0
    local bars = type(sd) == "table" and rawget(sd, "bars")
    -- (T-522) the screen scale the build will most likely see (saved by this character's last build): the pre-style
    -- measures its pixels with it (NS.PixelSize), so it makes the same sizes and the same look key as the build
    local predUI, predK = NS.LastScale()
    if type(bars) == "table" then
        NS.SetPredictedScale(predUI, predK)
        lookGen, lookOn, preKeys = lookGen + 1, true, true
        local okS, errS = pcall(function()
            for i = 1, math.min(#bars, #D.pool) do
                local cfg, o = bars[i], D.pool[#D.pool - i + 1]
                local gid = type(cfg) == "table" and cfg.group
                if o and type(gid) == "string" and D.groups[gid] and o:PreStyle(cfg, gid) then styled = styled + 1 end
            end
        end)
        lookOn = false
        NS.SetPredictedScale(nil)                -- (always: no later NS.PixelSize may answer for a guess)
        if not okS then NS.Error("pre-style", errS) end
        if styled == 0 then preKeys = false end
    end
    D.preStyled = styled
    -- (T-520) the screen scale the pre-style measured its pixels with: the predicted one when the character has a saved
    -- one, else the game's of this moment. The game may apply the UI scale after ADDON_LOADED (VARIABLES_LOADED /
    -- PLAYER_LOGIN); D.PreStyleRefresh styles again at PLAYER_LOGIN only if the real scale then differs.
    D.preScale, D.preK = predUI or UIParent:GetEffectiveScale(), predK or NS.PixelFactor()
    D.preScaleSaved = predUI ~= nil
    if styled > 0 then D.WatchScale() end
    return made, madeG, styled
end

-- (T-520) The look key holds pixel-exact sizes, which follow the effective scale. If it changed after the pre-style
-- (the UI scale cvar applied late) and before the first build, the pooled pre-styled bars are styled again for the
-- new scale: out of combat, same code, the key still checked in the build (a stale one would only cost a full style).
-- (T-522) The pre-style measured with the saved scale of the last build when there is one (D.PreMake), so on a
-- login with an unchanged UI scale nothing differs here. Events before PLAYER_LOGIN only note what they see (the
-- scale may still move): the decision is taken at PLAYER_LOGIN and by a later scale event, the last moment before
-- the first build. Every outcome is a load timeline mark (/ncdm perf load).
function D.PreStyleRefresh(event)
    if InCombatLockdown() or D.built or #D.objs > 0 or not D.preStyled or D.preStyled == 0 then return end
    local sc, k = UIParent:GetEffectiveScale(), NS.PixelFactor()
    local same = sc == D.preScale and k == D.preK
    local src = D.preScaleSaved and "predicted" or "measured at load"
    -- (T-527) "build": the first D.Rebuild that will bind is about to run (a spec-ready build can come before PLAYER_LOGIN,
    -- and the scale may have moved since the last event): decided now, no deferral
    if event == "PLAYER_LOGIN" or event == "build" then D.loginSeen = true end
    -- (T-564) a SAVED guess that differs at PLAYER_LOGIN or a later scale event is not acted on before the build:
    -- another addon may still set UIParent's scale to it (seen: 0.5333 at PLAYER_LOGIN, 0.64 set later, so a
    -- refresh there styled every bar for a scale that never reached the build). The build decides ("build" below).
    -- A guess measured at load (no saved scale) keeps the PLAYER_LOGIN decision as before.
    if D.loginSeen and event ~= "build" and D.preScaleSaved and not same then
        if NS.LoadMark then
            NS.LoadMark(("pre-style refresh deferred at %s: scale %.4f (predicted %.4f), decided at the build"):format(
                tostring(event), sc, D.preScale))
        end
        return
    end
    if not D.loginSeen then
        if NS.LoadMark and not same then
            NS.LoadMark(("pre-style refresh deferred at %s: scale %.4f (%s %.4f), decided at PLAYER_LOGIN"):format(
                tostring(event), sc, src, D.preScale))
        end
        return
    end
    if same then
        -- one "not needed" mark per login: a decision already marked at PLAYER_LOGIN is not repeated at the build
        if NS.LoadMark and not D.preDecided then
            NS.LoadMark(("pre-style refresh not needed at %s: scale as %s (%.4f)"):format(tostring(event), src, sc))
        end
        D.preDecided = true
        return
    end
    D.preDecided = true
    D.preScale, D.preK, D.preScaleSaved = sc, k, false
    local t0 = debugprofilestop()
    local n = 0
    lookGen, lookOn = lookGen + 1, true
    local ok, err = pcall(function()
        for _, o in ipairs(D.pool) do
            local cfg = o.preCfg
            local gid = cfg and cfg.group
            if cfg and type(gid) == "string" and D.groups[gid] and o:PreStyle(cfg, gid) then n = n + 1 end
        end
    end)
    lookOn = false
    if not ok then NS.Error("pre-style refresh", err) end
    D.preRefreshed = (D.preRefreshed or 0) + n            -- (shown on the count line of /ncdm perf load)
    if NS.LoadMark then
        NS.LoadMark(("pre-style refresh at %s: %d bars, %.1f ms (scale %.4f, was %s)"):format(
            tostring(event), n, debugprofilestop() - t0, sc, src))
    end
end

local scaleWatch
function D.WatchScale()
    if scaleWatch then return end
    scaleWatch = CreateFrame("Frame")
    scaleWatch:RegisterEvent("VARIABLES_LOADED")
    scaleWatch:RegisterEvent("PLAYER_LOGIN")
    scaleWatch:RegisterEvent("UI_SCALE_CHANGED")
    scaleWatch:RegisterEvent("DISPLAY_SIZE_CHANGED")
    scaleWatch:SetScript("OnEvent", function(self, event)
        if D.built then
            self:UnregisterAllEvents()
            return
        end
        local ok, err = pcall(D.PreStyleRefresh, event)
        if not ok then NS.Error("pre-style refresh", err) end
    end)
end

function D.Init()
    D.ready = true
    -- always start locked: unlock mode is for when you open it
    NS.Unlock.SetLocked(true)
    -- Rebuild makes the spec's groups (and waits if the spec isn't known yet)
    D.rebuildWhy = D.rebuildWhy or "D.Init"      -- (T-488)
    D.Rebuild()
end
