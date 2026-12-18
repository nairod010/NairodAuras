-- Container effects: the pandemic / glow looks (border, dots, flash, proc, pixel glow, autocast), their paths and ants.
-- Owner: Tracker (Sources). Load: core, after Sources\Container\Base.lua.
-- Must not: call protected API in combat, compare or do arithmetic on a secret value, build effect parts in combat.
-- Split from Sources/Container.lua (T-594 plan, step 1): section C. No file-level name is taken from Base.
local ADDON, NS = ...
local K = NS.Containers
local S = K.Shared

----------------------------------------------------------------------------
-- Pandemic effect
-- The game works out the refresh (pandemic) window itself and, during it,
-- shows a region we register and plays our animations (CustomAuraButton:
-- AddPandemicRegion / AddPandemicActiveAnimation). Addon code couldn't time
-- it: debuff timings are secret in combat. The region's shown state belongs
-- to the game, so a bar with the effect off fades the region out instead.
-- Three looks, all built up front: a pulsing border, a dotted border whose
-- two sets of dashes blink in turn (it seems to march), and a flash.
----------------------------------------------------------------------------

K.DASHES = 120     -- dash textures per button (enough for a 600-wide bar)

local WHITE = "Interface\\Buttons\\WHITE8X8"

local function Pulse(frame, from, to, secs)
    local ag = frame:CreateAnimationGroup()
    ag:SetLooping("BOUNCE")
    local a = ag:CreateAnimation("Alpha")
    a:SetFromAlpha(from)
    a:SetToAlpha(to)
    a:SetDuration(secs)
    a:SetSmoothing("IN_OUT")
    return ag
end

-- A "path": marks circling the border, spaced evenly (Pixel Glow: short
-- lines; Autocast: sparkles). Up to K.MAX_MARKS are built; the look decides
-- how many run. A mark may start anywhere on the border, so its lap is five
-- pieces: the rest of its starting edge, the three other edges, then the
-- start of its first edge again; each piece is a texture shown in turn while
-- it slides. Only engine animations: they keep running while the game locks
-- the aura button in combat (a per-frame Lua mover would be refused there).
K.MAX_MARKS = 12

-- each edge: where a mark on it is anchored, and which way it slides
local EDGES = {
    { point = "TOPLEFT", dx = 1, dy = 0, horizontal = true },      -- top, left to right
    { point = "TOPRIGHT", dx = 0, dy = -1, horizontal = false },   -- right, downwards
    { point = "BOTTOMRIGHT", dx = -1, dy = 0, horizontal = true }, -- bottom, right to left
    { point = "BOTTOMLEFT", dx = 0, dy = 1, horizontal = false },  -- left, upwards
}

local function NewPath(parent, sparkle)
    local path = { frame = CreateFrame("Frame", nil, parent), marks = {}, sparkle = sparkle }
    path.frame:SetAllPoints(parent)
    for n = 1, K.MAX_MARKS do
        local m = { tex = {}, moves = {}, ag = path.frame:CreateAnimationGroup() }
        m.ag:SetLooping("REPEAT")
        local order, prev = 1, nil
        for piece = 1, 5 do
            local t = path.frame:CreateTexture(nil, "OVERLAY", nil, 7)
            if sparkle then
                t:SetTexture("Interface\\Cooldown\\star4")
                t:SetBlendMode("ADD")
            else
                t:SetTexture(WHITE)
            end
            t:SetAlpha(0)
            m.tex[piece] = t
            local on = m.ag:CreateAnimation("Alpha")
            on:SetTarget(t); on:SetFromAlpha(1); on:SetToAlpha(1); on:SetDuration(0.001); on:SetOrder(order)
            if prev then
                local off = m.ag:CreateAnimation("Alpha")
                off:SetTarget(prev); off:SetFromAlpha(0); off:SetToAlpha(0); off:SetDuration(0.001); off:SetOrder(order)
            end
            local move = m.ag:CreateAnimation("Translation")
            move:SetTarget(t)
            move:SetOrder(order + 1)
            m.moves[piece] = move
            order, prev = order + 2, t
        end
        local last = m.ag:CreateAnimation("Alpha")
        last:SetTarget(prev); last:SetFromAlpha(0); last:SetToAlpha(0); last:SetDuration(0.001); last:SetOrder(order)
        path.marks[n] = m
    end
    return path
end

-- Lays `count` marks evenly round a w x h frame; len / thick in px, period:
-- seconds per lap. Marks past `count` are hidden.
local function LayPath(path, w, h, len, thick, period, c, count)
    count = math.max(1, math.min(K.MAX_MARKS, count or 4))
    local runs = { w - len, h - len, w - len, h - len }
    local per = runs[1] + runs[2] + runs[3] + runs[4]
    path.count = count
    for n, m in ipairs(path.marks) do
        local used = n <= count and per > 0
        m.used = used
        for _, t in ipairs(m.tex) do t:SetShown(used) end
        if used then
            -- where this mark starts on the lap: edge k, `o` px along it
            local at = per * (n - 1) / count
            local k = 1
            while k < 4 and at >= runs[k] do
                at = at - runs[k]
                k = k + 1
            end
            local o = math.min(at, runs[k])
            -- the five pieces: { edge, start along it, length run }
            local pieces = {
                { k, o, runs[k] - o },
                { k % 4 + 1, 0, runs[k % 4 + 1] },
                { (k + 1) % 4 + 1, 0, runs[(k + 1) % 4 + 1] },
                { (k + 2) % 4 + 1, 0, runs[(k + 2) % 4 + 1] },
                { k, 0, o },
            }
            for i, pc in ipairs(pieces) do
                local e, start, run = EDGES[pc[1]], pc[2], pc[3]
                local t = m.tex[i]
                t:ClearAllPoints()
                t:SetPoint(e.point, path.frame, e.point, e.dx * start, e.dy * start)
                if path.sparkle then
                    t:SetSize(thick, thick)
                elseif e.horizontal then
                    t:SetSize(len, thick)
                else
                    t:SetSize(thick, len)
                end
                t:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
                m.moves[i]:SetOffset(e.dx * run, e.dy * run)
                m.moves[i]:SetDuration(math.max(0.001, period * run / per))
            end
        end
    end
end

-- Pixel glow, "marching ants" (the technique of Blizzard's own
-- MarchingAntsTemplate, Blizzard_SharedXML/MarchingAnts.xml): each edge is
-- one texture of a repeating dash, its texture coordinates running round
-- the border in dash units (u goes 0 -> lines clockwise from the top-left
-- corner, each side picking up where the previous one ends, so dashes flow
-- round the corners). One TextureCoordTranslation per edge slides u by one
-- dash per step and loops: the engine scrolls it, no Lua per frame, so it
-- keeps running while the game locks the aura button in combat.
-- The dash length is the texture's duty cycle: Media/ants/dashNN.tga is a
-- 64 px repeat with NN/16 of it lit. Optional dark track under the dashes.
local ANTS = "Interface\\AddOns\\" .. NS.ADDON .. "\\Media\\ants\\dash%02d.tga"   -- built once at load, from the addon's folder name
local SIDES = { "top", "right", "bottom", "left" }

-- strips and their scrolling come from Ants.xml (NairodCDMAntsTemplate)
local CAP = { top = "Top", right = "Right", bottom = "Bottom", left = "Left" }

local function NewAnts(parent)
    local f = CreateFrame("Frame", nil, parent, "NairodCDMAntsTemplate")
    f:SetAllPoints(parent)
    local a = { frame = f, track = {}, edge = {}, slides = {}, ag = f.Scroll }
    for i, side in ipairs(SIDES) do
        local t = f["Track" .. CAP[side]]
        t:SetTexture(WHITE)
        a.track[side] = t
        a.edge[side] = f[CAP[side]]
        a.slides[i] = f.Scroll["Slide" .. CAP[side]]
    end
    return a
end

-- the 4 strips of a border, `t` px thick (the sides stop short of the top
-- and bottom ones so a translucent track isn't drawn twice in the corners)
local function PlaceStrips(f, set, t, inset)
    local top, right, bottom, left = set.top, set.right, set.bottom, set.left
    for _, x in pairs(set) do x:ClearAllPoints() end
    top:SetPoint("TOPLEFT", f, "TOPLEFT"); top:SetPoint("TOPRIGHT", f, "TOPRIGHT"); top:SetHeight(t)
    bottom:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT"); bottom:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT"); bottom:SetHeight(t)
    local y = inset and t or 0
    left:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -y); left:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, y); left:SetWidth(t)
    right:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, -y); right:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, y); right:SetWidth(t)
end

-- lines: dashes round the border; len: dash length in px (0: 60% of the
-- spacing); t: thickness; lap: seconds per lap; track: colour of the
-- background strip, or nil for none
local function LayAnts(a, w, h, lines, len, t, lap, c, track)
    lines = math.max(1, math.floor(lines or 8))
    local perim = 2 * (w + h)
    if perim <= 0 then return end
    local spacing = perim / lines
    local duty = (len and len > 0) and (len / spacing) or 0.6
    local k = math.max(1, math.min(15, math.floor(duty * 16 + 0.5)))
    local tex = ANTS:format(k)
    for _, side in ipairs(SIDES) do
        local d = a.edge[side]
        d:SetTexture(tex, "REPEAT", "CLAMP", "NEAREST")
        d:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
    end
    PlaceStrips(a.frame, a.edge, t, false)
    -- u at the corners, clockwise from the top-left, in dashes
    local tr = w / spacing
    local br = (w + h) / spacing
    local bl = (2 * w + h) / spacing
    a.edge.top:SetTexCoord(0, tr, 0, 1)
    -- the sides take the horizontal dash turned on its side (8-value form:
    -- top-left, bottom-left, top-right, bottom-right corners)
    a.edge.right:SetTexCoord(tr, 0, br, 0, tr, 1, br, 1)
    a.edge.bottom:SetTexCoord(bl, br, 0, 1)
    a.edge.left:SetTexCoord(lines, 0, bl, 0, lines, 1, bl, 1)
    for _, x in pairs(a.track) do x:SetShown(track ~= nil) end
    if track then
        PlaceStrips(a.frame, a.track, t, true)
        for _, x in pairs(a.track) do x:SetVertexColor(track[1], track[2], track[3], track[4] or 0.8) end
    end
    -- one dash per step: a lap is `lines` steps
    local step = math.max(0.02, ((lap and lap > 0) and lap or 4) / lines)
    for _, slide in ipairs(a.slides) do slide:SetDuration(step) end
    pcall(a.ag.Restart, a.ag)
end

-- The looks, built once on `owner`: a border, two sets of dashes blinking in
-- turn, a flash, Blizzard's action button proc glow, a pixel glow and an
-- autocast shine. Shared by the pandemic effect and the glow.
local function NewEffect(owner)
    local e = {}
    e.root = CreateFrame("Frame", nil, owner)
    e.root:SetAllPoints(owner)
    e.border = CreateFrame("Frame", nil, e.root)
    e.border:SetAllPoints(e.root)
    e.edges = {}
    for i = 1, 4 do
        local t = e.border:CreateTexture(nil, "OVERLAY", nil, 7)
        t:SetTexture(WHITE)
        e.edges[i] = t
    end
    e.dotsA = CreateFrame("Frame", nil, e.root)
    e.dotsA:SetAllPoints(e.root)
    e.dotsB = CreateFrame("Frame", nil, e.root)
    e.dotsB:SetAllPoints(e.root)
    e.dashes = {}      -- the dash textures are made when "dots" is first picked (EnsureDashes)
    e.flash = CreateFrame("Frame", nil, e.root)
    e.flash:SetAllPoints(e.root)
    e.flashTex = e.flash:CreateTexture(nil, "OVERLAY", nil, 6)
    e.flashTex:SetAllPoints()
    e.flashTex:SetTexture(WHITE)
    e.flashTex:SetBlendMode("ADD")
    -- Blizzard's own action button proc loop (its atlas, our texture)
    e.proc = CreateFrame("Frame", nil, e.root)
    e.proc:SetAllPoints(e.root)
    e.procTex = e.proc:CreateTexture(nil, "OVERLAY", nil, 7)
    e.procTex:SetAtlas("UI-HUD-ActionBar-Proc-Loop-Flipbook")
    e.procTex:SetPoint("CENTER")
    local procAg = e.proc:CreateAnimationGroup()
    procAg:SetLooping("REPEAT")
    local flip = procAg:CreateAnimation("FlipBook")
    flip:SetTarget(e.procTex)
    flip:SetFlipBookRows(6)
    flip:SetFlipBookColumns(5)
    flip:SetFlipBookFrames(30)
    flip:SetFlipBookFrameWidth(0)
    flip:SetFlipBookFrameHeight(0)
    flip:SetDuration(1)

    -- nothing shows until a look is picked (StyleEffect)
    for _, f in ipairs({ e.border, e.dotsA, e.dotsB, e.flash, e.proc }) do f:Hide() end

    -- The pixel glow (e.pixel) and the autocast shine (e.spark) are the heavy
    -- parts (a sparkle path is 60 textures and ~180 animations): they are made
    -- by EnsurePixel / EnsureSpark the first time StyleEffect picks that look.
    -- Only the animations of e.anims are handed to the aura button when the
    -- owner registers them (AddPandemicActiveAnimation / AddAuraShownAnimation,
    -- Blizzard_CustomAuraButton.lua:276-337); the sparkle's are registered
    -- later through e.register, which the owner sets.
    e.owner = owner
    e.anims = {
        Pulse(e.border, 1, 0.25, 0.45),
        Pulse(e.dotsA, 1, 0.1, 0.3),
        Pulse(e.dotsB, 0.1, 1, 0.3),
        Pulse(e.flash, 0, 0.55, 0.35),
        procAg,
    }
    return e
end

-- Lazy parts. Creating them needs addon code to touch the effect's frames, which
-- the game locks together with the aura button while auras are secret: so it
-- happens out of combat only (or on a plain frame, e.free: the options
-- preview). A refusal or combat defers it: nothing shows until the next
-- restyle (K.pending / K.ovlStyle: RunPending), a real error falls back to the
-- plain border once, and is reported.
local function Deferred()
    K.pending = K.pending or true
    K.ovlStyle = true
    -- K.StyleButton compares this before and after: a styling that deferred
    -- something is never remembered as done
    K.deferred = (K.deferred or 0) + 1
end

local function CanBuild(e)
    return e.free or not InCombatLockdown()
end

-- true | nil, "defer" | nil, "fail"
local function Failed(e, flag, err)
    if K.Refused(err) then return nil, "defer" end
    e[flag] = true
    geterrorhandler()(err)
    return nil, "fail"
end

-- how many dashes LayDashes wants for a w x h frame (before the K.DASHES cap)
local function DashCount(w, h)
    local step, len = 10, 6
    local n = 0
    if w >= len then n = n + 2 * (math.floor((w - len) / step) + 1) end
    local span = h - len - step * 2
    if span >= 0 then n = n + 2 * (math.floor(span / step) + 1) end
    return n
end

-- Only as many dash textures as the size needs, up to K.DASHES; they go into the
-- two holder frames made with the effect (their blink animations are the ones
-- already registered, so nothing new is handed to the button).
local function EnsureDashes(e, need)
    need = math.min(K.DASHES, math.max(0, need or K.DASHES))
    if #e.dashes >= need then return true end
    if e.dashFail then return nil, "fail" end
    if not CanBuild(e) then return nil, "defer" end
    local ok, err = pcall(function()
        for i = #e.dashes + 1, need do
            local holder = (i % 2 == 1) and e.dotsA or e.dotsB
            local t = holder:CreateTexture(nil, "OVERLAY", nil, 7)
            t:SetTexture(WHITE)
            e.dashes[i] = t
        end
    end)
    if not ok then return Failed(e, "dashFail", err) end
    return true
end

-- The pixel glow strips (not registered with the button: see StyleEffect's
-- caller comments; it just loops on its own, showing the effect shows it).
local function EnsurePixel(e)
    if e.pixel then return true end
    if e.pixelFail then return nil, "fail" end
    if not CanBuild(e) then return nil, "defer" end
    local ok, ants = pcall(NewAnts, e.root)
    if not ok then return Failed(e, "pixelFail", ants) end
    ants.frame:Hide()
    if ants.ag then pcall(ants.ag.Play, ants.ag) end
    e.pixel = ants
    return true
end

-- The autocast shine: built whole (frames, textures and animations all exist
-- before the button validates them), then each lap's animation group is
-- registered through e.register. Once registered, a group can't gain
-- animations (Blizzard_AuraContainerUtil.lua:386-394), so nothing is added later.
local function EnsureSpark(e)
    if not e.spark then
        if e.sparkFail then return nil, "fail" end
        if not CanBuild(e) then return nil, "defer" end
        local ok, path = pcall(NewPath, e.root, true)
        if not ok then return Failed(e, "sparkFail", path) end
        path.frame:Hide()
        e.spark, e.sparkRegistered = path, 0
    end
    local marks = e.spark.marks
    if e.sparkRegistered >= #marks then return true end
    if not CanBuild(e) then return nil, "defer" end
    local ok, err = pcall(function()
        while e.sparkRegistered < #marks do
            local ag = marks[e.sparkRegistered + 1].ag
            if e.register then e.register(ag) end
            e.sparkRegistered = e.sparkRegistered + 1
            e.anims[#e.anims + 1] = ag
        end
    end)
    if not ok then return Failed(e, "sparkFail", err) end
    -- a plain frame (the preview) plays its animations itself
    if e.free then
        for i = 1, #marks do pcall(marks[i].ag.Play, marks[i].ag) end
    end
    return true
end

-- Dashes around the edge: length 6, gap 4, the given thickness.
local function LayDashes(e, w, h, t)
    local n, step, len = 0, 10, 6
    local function Put(point, x, y, dw, dh)
        n = n + 1
        local d = e.dashes[n]
        if not d then return false end
        d:ClearAllPoints()
        d:SetPoint(point, e.root, point, x, y)
        d:SetSize(dw, dh)
        d:Show()
        return true
    end
    for x = 0, w - len, step do
        if not Put("TOPLEFT", x, 0, len, t) then return end
        if not Put("BOTTOMLEFT", x, 0, len, t) then return end
    end
    for y = step, h - len - step, step do
        if not Put("TOPLEFT", 0, -y, t, len) then return end
        if not Put("TOPRIGHT", 0, -y, t, len) then return end
    end
    for i = n + 1, #e.dashes do e.dashes[i]:Hide() end
end

-- look: "proc" | "pixel" | "sparkle" | "border" | "dots" | "flash";
-- c: colour (nil keeps Blizzard's gold on "proc"); t: thickness; w, h: size
-- length: pixel glow line length in px (0 / nil: a quarter of the shorter side)
-- lap: seconds per lap for pixel glow / autocast (nil: 3 / 4)
local function StyleEffect(e, look, c, t, w, h, level, lines, length, lap, track)
    if level then e.root:SetFrameLevel(level) end
    look = look or "border"
    -- (T-668) the thickness is a whole number of screen pixels (not UI units, which are a fraction of a pixel
    -- or more at another UI scale): every edge, dash and line of a glow is then a crisp pixel row
    t = math.max(1, math.floor((t or 2) + 0.5)) * NS.PixelSize(e.root)
    -- the heavy looks are made on first use; not ready: draw the border when it
    -- can't be made at all, else nothing until the next out-of-combat restyle
    local ready, why = true, nil
    if look == "pixel" then
        ready, why = EnsurePixel(e)
    elseif look == "sparkle" then
        ready, why = EnsureSpark(e)
    elseif look == "dots" then
        ready, why = EnsureDashes(e, DashCount(w, h))
    end
    if not ready then
        if why == "defer" then Deferred() end
        look = (why == "fail") and "border" or nil
    end
    e.border:SetShown(look == "border")
    e.dotsA:SetShown(look == "dots")
    e.dotsB:SetShown(look == "dots")
    e.flash:SetShown(look == "flash")
    e.proc:SetShown(look == "proc")
    if e.pixel then e.pixel.frame:SetShown(look == "pixel") end
    if e.spark then e.spark.frame:SetShown(look == "sparkle") end
    if not look then return end
    if look == "proc" then
        -- the proc art reaches past the button, as on the action bars
        e.procTex:SetSize(w * 1.4, h * 1.4)
        if c then
            e.procTex:SetDesaturated(true)
            e.procTex:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
        else
            e.procTex:SetDesaturated(false)
            e.procTex:SetVertexColor(1, 1, 1, 1)
        end
        return
    end
    c = c or { 1, 0.85, 0.1, 1 }
    if look == "pixel" then
        LayAnts(e.pixel, w, h, lines, length, t, lap, c, track)
        return
    elseif look == "sparkle" then
        local size = math.max(6, t * 4)
        LayPath(e.spark, w, h, size, size, (lap and lap > 0) and lap or 4, c, lines)
        return
    end
    if look == "border" then
        local ed = e.edges
        for i = 1, 4 do
            ed[i]:ClearAllPoints()
            ed[i]:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
        end
        ed[1]:SetPoint("TOPLEFT"); ed[1]:SetPoint("TOPRIGHT"); ed[1]:SetHeight(t)
        ed[2]:SetPoint("BOTTOMLEFT"); ed[2]:SetPoint("BOTTOMRIGHT"); ed[2]:SetHeight(t)
        ed[3]:SetPoint("TOPLEFT"); ed[3]:SetPoint("BOTTOMLEFT"); ed[3]:SetWidth(t)
        ed[4]:SetPoint("TOPRIGHT"); ed[4]:SetPoint("BOTTOMRIGHT"); ed[4]:SetWidth(t)
    elseif look == "dots" then
        for _, d in ipairs(e.dashes) do d:SetVertexColor(c[1], c[2], c[3], c[4] or 1) end
        LayDashes(e, w, h, t)
    else
        e.flashTex:SetVertexColor(c[1], c[2], c[3], 1)
    end
end

-- a group's element size: the bar, or the icon
local function GroupSize(gid)
    local s = NS.StyleOf(gid)
    if s.display == "icons" then return NS.IconDims(s) end
    local W, H = NS.BarMetrics(s)
    return W, H
end

-- The glow and pandemic looks are global (the default, set on the group pages' Procs / Pandemic tabs): every aura's glow and
-- pandemic effect is drawn the same way. kind: "glow" | "pandemic".
-- cfg: the aura; its own look (cfg.glowLook / cfg.pandemicLook) wins
-- The look wins in this order: the aura's own, its group's, the default.
function K.ApplyLook(e, kind, w, h, level, cfg)
    local key = kind .. "Look"
    local g = cfg and NS.Group(NS.GroupOf(cfg))
    local L = (cfg and cfg[key]) or (g and g.style and g.style[key])
        or ((kind == "glow") and NS.db.glowLook or NS.db.pandemicLook)
    local look = L.style or "proc"
    -- Blizzard's proc glow keeps its gold unless asked to take the colour
    local color = (look ~= "proc" or L.tint) and (L.color or { 1, 0.85, 0.1, 1 }) or nil
    local track = L.track and (L.trackColor or { 0.05, 0.05, 0.05, 0.8 }) or nil
    StyleEffect(e, look, color, L.thickness, w, h, level, L.lines, L.length, L.lap, track)
end

-- shared with the options window's preview
-- (the preview draws on a plain frame: its effects may build parts in combat)
function K.NewEffect(owner)
    local e = NewEffect(owner)
    e.free = true
    return e
end
K.StyleEffect = StyleEffect
K.GroupSize = GroupSize

-- shared with the other Sources/Container files (they alias what they use at load)
S.Deferred, S.GroupSize, S.NewEffect, S.WHITE = Deferred, GroupSize, NewEffect, WHITE
