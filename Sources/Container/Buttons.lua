-- Container buttons: the bar look built inside each aura button, its styling signatures, group options, flow and Configure.
-- Owner: Tracker (Sources). Load: core, after Sources\Container\Effects.lua.
-- Must not: call protected API in combat, compare or do arithmetic on a secret value, configure a container in combat.
-- Split from Sources/Container.lua (T-594 plan, step 1): sections D and E. Aliases of Base and Effects names are taken
-- at load; QueueAdd and applyN are reached through S at run time (Stage.lua defines them, loaded after this file).
local ADDON, NS = ...
local K = NS.Containers
local S = K.Shared

local ColdNote, dps, heapKB = S.ColdNote, S.dps, S.heapKB
local DISPEL, Key, SetBoxShown, Refetch = S.DISPEL, S.Key, S.SetBoxShown, S.Refetch
local Deferred, GroupSize, NewEffect = S.Deferred, S.GroupSize, S.NewEffect

-- Registered with the aura button when the effect is made
-- (Blizzard_CustomAuraButton.lua:257-299; the button validates that every
-- object is its descendant and then locks it, and refuses calls while it is
-- locked): so the effect is made only for a bar that has the pandemic effect
-- on (EnsurePandemic), from initializeFrame or an out-of-combat restyle.
-- The effect is made once and kept (p.panE); only the registration is retried
-- after a refusal (p.panRegion, p.panTodo = animation groups not yet handed
-- over), so a long lockout never orphans a fresh set of frames.
local function BuildPandemic(button, p)
    if not p.panE then
        local e = NewEffect(button)
        e.register = function(ag) button:AddPandemicActiveAnimation(ag) end
        e.root:SetAlpha(0)       -- invisible until it is fully registered
        p.panE, p.pan = e, e.root
        p.panTodo = {}
        for i, ag in ipairs(e.anims) do p.panTodo[i] = ag end
    end
    if not p.panRegion then
        button:AddPandemicRegion(p.panE.root)
        p.panRegion = true
    end
    while #p.panTodo > 0 do
        button:AddPandemicActiveAnimation(p.panTodo[1])
        table.remove(p.panTodo, 1)
    end
    p.panReady = true
end

-- true when p.panE is built and registered. A refusal (combat, or the button
-- locked while auras are secret) retries the missing registration at the next
-- restyle; any other error is reported once and the bar goes without the effect.
local function EnsurePandemic(button, p)
    if p.panReady then return true end
    if p.panBroken then return false end
    if InCombatLockdown() then
        Deferred()
        return false
    end
    local ok, err = pcall(BuildPandemic, button, p)
    if ok then return true end
    if K.Refused(err) then
        Deferred()
    else
        p.panBroken = true
        geterrorhandler()(err)
    end
    return false
end

-- on: the caller's own answer (the gold swipe overlay asks by cfg.buffSwipe.pandemic);
-- nil: the bar's own cfg.pandemic
local function StylePandemic(p, cfg, on)
    if on == nil then on = cfg and cfg.pandemic == true end
    if not p.panReady then
        -- an effect nobody uses is never made
        if not on then return end
        if not EnsurePandemic(p.f, p) then return end
    end
    p.pan:SetAlpha(on and 1 or 0)
    if not on then return end
    local w, h = GroupSize(p.gid)
    K.ApplyLook(p.panE, "pandemic", w, h, p.text:GetFrameLevel() + 1, cfg)
end

-- The timer text, formatted by the game itself (so it runs in combat): our
-- format through a rule formatter (Data.lua NS.TimeFormatter), or the game's
-- own "12 s" style. Remembered first, so a refusal isn't retried every restyle.
local function BindTime(button, p, fmt)
    p.timeFmt = fmt
    local F = NS.TimeFormatter(fmt)
    if F and pcall(button.SetDurationText, button, p.time, { textFormatter = F }) then return end
    pcall(button.SetDurationText, button, p.time)
end

-- Our widgets inside a fresh aura button, handed to the button to drive.
-- Runs once per button, while addon code may still touch it.
local function Build(button, key, gid)
    local p = { f = button, key = key, gid = gid, active = true, container = true }
    p.border = NS.Outline(button)
    p.border:SetAllPoints()
    p.border:SetTexture("Interface\\Buttons\\WHITE8X8")
    p.icon = button:CreateTexture(nil, "ARTWORK")
    p.fill = CreateFrame("StatusBar", nil, button)
    p.bg = p.fill:CreateTexture(nil, "BACKGROUND")
    p.bg:SetAllPoints()
    p.spark = p.fill:CreateTexture(nil, "OVERLAY")
    p.spark:SetTexture("Interface\\CastingBar\\UI-CastingBar-Spark")
    p.spark:SetBlendMode("ADD")
    -- the icon display's swipe; the game drives it (its shown state is the
    -- game's too, so the bar display fades it out instead of hiding it)
    p.cd = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
    p.cd:SetDrawEdge(false)
    p.cd:SetHideCountdownNumbers(true)
    p.text = CreateFrame("Frame", nil, button)
    p.text:SetAllPoints()
    p.name = p.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    p.name:SetWordWrap(false)
    p.name:SetJustifyH("LEFT")
    p.time = p.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    p.time:SetJustifyH("RIGHT")
    p.stk = p.text:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    if button.EnableMouse then button:EnableMouse(false) end

    button:SetIcon(p.icon)
    button:SetDurationBar(p.fill, {
        direction = Enum.StatusBarTimerDirection.RemainingTime,
        interpolation = Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.Immediate or nil,
    })
    BindTime(button, p, NS.StyleOf(gid).timeFormat or "dec1")
    button:SetApplicationCount(p.stk)
    button:SetDurationCooldown(p.cd)
    -- the pandemic effect is optional extra, made by the first style that wants
    -- it (StylePandemic: K.StyleButton below), so a bar without it costs nothing
    K.parts[button] = p
    K.StyleButton(button, p, true)
end

-- a spell's name as plain text, nil while the game can't tell
local function SpellNameOf(id)
    if not (C_Spell and C_Spell.GetSpellName) then return nil end
    local ok, n = pcall(C_Spell.GetSpellName, id)
    if ok and not (issecretvalue and issecretvalue(n)) and type(n) == "string" and n ~= "" then return n end
    return nil
end

-- The name of a bar, known without the game's help: the bar's own name, else
-- the spell's. One spell ID: its name. Several IDs (often variants of one
-- spell): the one name they all share; if two IDs have different names the game's
-- name stays (nil). Second result true while a name can't be found yet.
local function KnownName(cfg)
    if not cfg or cfg.kindGroup then return nil end   -- a kind group shows whatever the game gives
    local ids = cfg.spellIDs
    if type(ids) ~= "table" or #ids == 0 then ids = { cfg.spellID } end
    for _, id in ipairs(ids) do
        if type(id) ~= "number" then return nil end
    end
    local own = cfg.name
    if #ids == 1 and type(own) == "string" and own ~= "" then return own end
    local shared, missing
    for _, id in ipairs(ids) do
        local n = SpellNameOf(id)
        if n == nil then
            missing = true
        elseif shared == nil then
            shared = n
        elseif shared ~= n then
            return nil            -- really different names: the game's one
        end
    end
    if missing then return nil, true end
    if type(own) == "string" and own ~= "" then return own end
    return shared
end

-- The aura's own name, or ours in its place: a custom label, which Bar:Style
-- writes; or a name we know without the game (one spell ID, or several IDs that
-- share one name), so it never waits for the game to fill it in. Everything
-- here is a saved setting or a plain spell name.
local function BindName(button, p, cfg)
    local custom = cfg and cfg.label and cfg.label ~= ""
    local own, unresolved
    if not custom then own, unresolved = KnownName(cfg) end
    -- the text we write ourselves: Bar:Style / StyleIcon write it, after the
    -- font, width and anchors are set (a text written before them is laid out
    -- with nothing, and the same text written again later is not laid out again)
    p.ownName = own
    if custom or own then
        if p.nameBound then
            button:ClearSpellName()
            p.nameBound = false
        end
        p.nameTries = nil
        return
    end
    if unresolved then
        -- the spell's data may not be loaded yet: ask again at the next restyle
        -- (a few times), the game's own name meanwhile
        p.nameTries = (p.nameTries or 0) + 1
        if p.nameTries <= 3 then Deferred() end
    end
    if not p.nameBound then
        button:SetSpellName(p.name)
        p.nameBound = true
    end
end

-- The game locks aura buttons (DenyTaintedAccessWhenAurasAreSecret) while
-- auras are secret: in combat, but also through a whole Mythic+ key, a boss
-- encounter or a restricted map, out of combat too. Touching one then errors
-- ("calling 'Show' on bad self"), so restyles wait until neither holds.
-- Out of combat we simply try, and a refusal (the game's "forbidden" /
-- "bad self" error) queues the restyle quietly instead of reporting it.
function K.Locked() return InCombatLockdown() end

function K.Refused(err)
    -- (T-635) a secret error is never string-searched: it counts as a refusal (retried later, as before)
    if issecretvalue and issecretvalue(err) then return true end
    return type(err) == "string" and (err:find("forbidden", 1, true) or err:find("bad self", 1, true)) ~= nil
end

----------------------------------------------------------------------------
-- Style a button once, skip it while nothing that shapes its look changed.
-- A button's "signature" is a string of everything its styling reads: only
-- saved settings, our own sizes and resolved media paths, never aura data.
-- It is compared by content (a changed number anywhere in the bar's config or
-- the group's whole style differs), so no hand-picked field list can go stale.
-- A shared bar (a link reading through its metatable) is followed to the real
-- bar first (ButtonSig).
----------------------------------------------------------------------------
K.stat = { styled = 0, skipped = 0 }
function K.ResetStats() K.stat.styled, K.stat.skipped = 0, 0 end

-- stable text for a settings value (keys sorted, depth limited)
local keyOrder = function(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then return ta < tb end
    if ta == "number" or ta == "string" then return a < b end
    return tostring(a) < tostring(b)
end
local function Ser(v, out, depth)
    if issecretvalue and issecretvalue(v) then out[#out + 1] = "?" return end
    local t = type(v)
    if t == "table" then
        if depth > 8 then out[#out + 1] = "~" return end
        local keys, n = {}, 0
        for k in pairs(v) do n = n + 1; keys[n] = k end
        table.sort(keys, keyOrder)
        out[#out + 1] = "{"
        for i = 1, n do
            local k = keys[i]
            out[#out + 1] = tostring(k)
            out[#out + 1] = "="
            Ser(v[k], out, depth + 1)
            out[#out + 1] = ","
        end
        out[#out + 1] = "}"
    elseif t == "string" then
        out[#out + 1] = #v .. ":" .. v
    elseif t == "number" or t == "boolean" then
        out[#out + 1] = tostring(v)
    else
        out[#out + 1] = t
    end
end
local function Text(v)
    local out = {}
    Ser(v, out, 0)
    return table.concat(out)
end

-- one pass (K.StyleAll, or configuring the groups) computes each part once
local pass

-- what is global to every button
local function GlobalSig()
    if pass and pass.glob then return pass.glob end
    local pw, ph
    if GetPhysicalScreenSize then pw, ph = GetPhysicalScreenSize() end
    local s = table.concat({
        tostring(NS.PixelSize(UIParent)), tostring(UIParent:GetEffectiveScale()),
        tostring(pw), tostring(ph), tostring(STANDARD_TEXT_FONT),
        Text(NS.db.textLayout), Text(NS.db.pandemicLook), Text(NS.db.glowLook),
    }, "|")
    if pass then pass.glob = s end
    return s
end

-- a group's whole style and the media files its names resolve to now
local function GroupSig(gid)
    if pass and pass.grp[gid] then return pass.grp[gid] end
    local st = NS.StyleOf(gid)
    local M = NS.Media
    local s = table.concat({
        Text(st), tostring(M.Fetch("font", st.font)), tostring(M.Fetch("statusbar", st.texture)),
        tostring(M.Fetch("statusbar", st.bgTexture)), GlobalSig(),
    }, "|")
    if pass then pass.grp[gid] = s end
    return s
end

-- nil when it can't be worked out: the button is then styled every time
local function ButtonSig(gid, cfg)
    local ok, s = pcall(function()
        -- a bar shared between specs is a link: a table holding only ref and
        -- group, reading everything else through its metatable (pairs would not
        -- see that). Take the real bar, plus the link's own group.
        local mt = getmetatable(cfg)
        local real = mt and mt.shared or cfg
        return GroupSig(gid) .. "|" .. tostring(rawget(cfg, "group")) .. "|" .. Text(real)
    end)
    if ok then return s end
    NS.Error("container signature", s)
    return nil
end

local function LayoutSig(gid, i)
    -- (a shared row changes the cells and the line size without any style change)
    local ok, s = pcall(function()
        local plan = K.rows[gid]
        -- (T-780) the match-width leftover pixels (runtime, not in the style) change the groups' spacing
        local x = NS.IconExtra[NS.StyleOf(gid)]
        return GroupSig(gid) .. "|" .. i .. "|" .. (plan and K.RowSig(gid, plan) or "") .. "|" .. (x and (x.e .. "/" .. x.n .. (plan and ("/" .. plan.nOwn .. "/" .. plan.n.player .. "/" .. plan.n.target) or "")) or "")
    end)
    if not ok then NS.Error("container layout signature", s) end    -- (T-638) a nil still means: restyle every time
    return ok and s or nil
end

local function BeginPass() pass = { grp = {} } end
local function EndPass() pass = nil end

-- the button's own surroundings (not saved settings): its parent's frame level
-- and its effective scale, both plain numbers; nil when not readable
local function Env(button)
    local ok, lvl, scale = pcall(function()
        local par = button:GetParent()
        return par and par:GetFrameLevel() or 0, button:GetEffectiveScale()
    end)
    if not ok or issecretvalue and (issecretvalue(lvl) or issecretvalue(scale)) then return nil end
    return lvl, scale
end

-- force: styling from initializeFrame (allowed before the lock applies)
-- sig: the button's signature, when the caller has it already
function K.StyleButton(button, p, force, sig)
    local cfg = K.cfgOf[p.key]
    if not cfg then return end
    if not force and K.Locked() then
        K.pending = K.pending or true
        return
    end
    -- another bar on this button: its name lookup starts afresh
    if p.cfg ~= cfg then p.nameTries = nil end
    p.cfg = cfg
    if p.overlay then sig = nil else sig = sig or ButtonSig(p.gid, cfg) end
    local lvl, scale = Env(button)
    if sig and lvl and p.sig == sig and p.sigLvl == lvl and p.sigScale == scale then
        K.stat.skipped = K.stat.skipped + 1
        return
    end
    -- not remembered as done until it finished without error or deferral
    p.sig = nil
    local deferredBefore = K.deferred or 0
    K.stat.styled = K.stat.styled + 1
    local ok, err = pcall(function()
        BindName(button, p, cfg)
        -- the timer text format changed: hand the text over again
        local fmt = NS.StyleOf(p.gid).timeFormat or "dec1"
        if p.timeFmt ~= fmt then BindTime(button, p, fmt) end
        NS.Display.StyleParts(p)
        -- Every aura here (buff or debuff) is a timer that runs out, so its icon
        -- swipe starts clear and darkens as it runs down (the "reverse" look),
        -- unlike a cooldown icon; the "Buffs: swipe starts clear" style option
        -- still turns it off. Set after StyleParts, which only reverses buffs.
        -- Plain widget setting on our own cooldown, no aura data is read.
        if p.cd then
            local okR, errR = pcall(p.cd.SetReverse, p.cd, NS.StyleOf(p.gid).buffSwipeReverse ~= false)
            if not okR and K.Refused(errR) then Deferred() end
        end
        StylePandemic(p, cfg)
    end)
    if not ok then
        if K.Refused(err) then K.pending = K.pending or true else geterrorhandler()(err) end
    elseif sig and lvl and (K.deferred or 0) == deferredBefore then
        p.sig, p.sigLvl, p.sigScale = sig, lvl, scale
    end
end

-- T-153: the gap between icons ALONG the vertical axis of an icon group: the count sits above
-- its icon, so every row (columns: every icon of a column) leaves room for it, as
-- NS.IconLayout / D.IconCell do for our own icons
-- (T-154: only an aura group has the room: NS.StackRoom of its gid)
local function GapV(s, gid) return NS.IconGap(s) + NS.StackRoom(s, nil, gid) end

-- (T-782) Match width in a SHARED row (own icons + player buffs + target debuffs in one line). SyncOne's leftover pixels
-- (NS.IconExtra) are handed out here over the gaps that aura cells carry: the gap after cell k (k = 1 .. n - 1, own icons
-- first) is the width of that cell, and the gap after the last own icon is the start offset of the first container
-- (Apply.lua PlaceRow). Our own icons are placed by Render (slot * step) and carry none, so the pixels are spread over
-- gaps first .. n - 1 only (a gap may then get more than 1 px). Only when SyncOne's n is exactly the configured row
-- (own + player + target, one line); otherwise 0 and the row is floor-fit as before. Returns UI units. Settings only:
-- the configured counts of the plan and the stored extra, never a live aura count.
function K.RowGapExtra(s, plan, k)
    local x = NS.IconExtra[s]
    if not (x and plan and plan.n and k >= 1) then return 0 end
    local n = plan.nOwn + plan.n.player + plan.n.target
    local first = math.max(plan.nOwn, 1)
    local m = n - first
    if x.n ~= n or m < 1 or k < first or k > n - 1 then return 0 end
    local j = k - first + 1
    return (math.floor(j * x.e / m) - math.floor((j - 1) * x.e / m)) * NS.PixelSize(UIParent)
end

-- (T-503) WHICH BUTTONS OF A GROUP CAN EVER CARRY AN AURA. AddAuraGroup makes a batch of 10 buttons up front
-- (Blizzard_CustomAuraContainer.lua:294-302, FrameCreationBatchSize = 10 at Blizzard_AuraContainerShared.lua:105) and
-- calls initializeFrame for each in creation order (Blizzard_AuraContainerFrameProviders.lua:77-81, 99-103). A
-- group hands a button out in AcquireFrame, which pops the LAST of availableFrames (FrameProviders.lua:115-125:
-- table.remove without an index) and ReleaseFrame pushes it back on top (:127-140): a stack. A refresh releases the
-- stale frames before it acquires, and never holds more than maxFrameCount frames (Blizzard_AuraContainerGroups.lua
-- :239, :247-250, :273-287, :315-324). So at any time at most maxFrameCount buttons are out, they are always the top
-- of the stack, and the top maxFrameCount buttons of the first batch are the LAST ones created. Only when all 10 are
-- out does the provider make another batch (FrameProviders.lua:116-118), whose buttons are made with the same
-- initializeFrame and go on top. Therefore: the last maxFrameCount + 1 buttons of the first batch (one spare) and every
-- button of a later batch get the full Build; the others are bare (nothing is made for them and nothing of ours
-- is ever shown there). maxFrameCount of a group is fixed at AddAuraGroup (no SetAuraGroupMaxFrameCount call in
-- this file). Safety net: if a bare button is ever shown, K.StyleAll builds it out of combat (LateBuildBare).
K.btn = { full = 0, bare = 0, late = 0 }         -- counters for /ncdm debug and /ncdm perf load
K.bare = setmetatable({}, { __mode = "k" })      -- bare button -> { key, gid }
K.keyGid = {}                                    -- (T-648) unit box aura-group key -> the bar group it serves now
local btnMade = {}                               -- group key -> buttons created so far (initializeFrame calls)

local function InitGroupButton(button, key, gid, count)
    local n = (btnMade[key] or 0) + 1
    btnMade[key] = n
    local batch = (CustomAuraContainerConstants and CustomAuraContainerConstants.FrameCreationBatchSize) or 10
    if n > batch or n > batch - (count + 1) then
        K.btn.full = K.btn.full + 1
        Build(button, key, gid)
        return
    end
    K.btn.bare = K.btn.bare + 1
    K.bare[button] = { key = key, gid = gid }
    pcall(button.EnableMouse, button, false)
end

-- the safety net: a bare button that turns out to be shown gets the full Build, out of combat (K.StyleAll
-- only runs then). Returns its parts, or nil.
local function LateBuildBare(button)
    local b = K.bare[button]
    if not b then return nil end
    local okS, on = pcall(button.IsShown, button)
    if not okS or (issecretvalue and issecretvalue(on)) or on ~= true then return nil end
    K.bare[button] = nil
    K.btn.late = K.btn.late + 1
    local ok, err = pcall(Build, button, b.key, b.gid)
    if not ok then
        NS.Error("late button build", err)
        K.pending = K.pending or true
        return nil
    end
    return K.parts[button]
end

-- kgid: the group id the container was made for (T-648: a reused unit box keeps it in every aura-group key); nil
-- (measuring clones) = gid. gid is the group the container serves now: styles read it.
local function GroupOptions(gid, unit, i, cfg, kgid)
    local s = NS.StyleOf(gid)
    local ids = {}
    for _, id in ipairs(cfg.spellIDs or { cfg.spellID }) do ids[id] = true end
    local key = Key(kgid or gid, unit, i)
    local filters = { includeSpellIDs = ids }
    local count = 1
    if cfg.kindGroup then
        -- debuffs on you by kind: category filters only (no spell ID), and each
        -- kind leaves out what an earlier kind of the same group takes
        local k, kinds = cfg.kindGroup, cfg.kinds or {}
        filters = {}
        count = cfg.max or K.SELF_DEFAULT_MAX
        if k == "boss" then
            filters.isBossAura = true
        elseif k == "dispel" then
            filters.includeDispelTypes = DISPEL
            if kinds.boss then filters.isBossAura = false end
        else
            filters.isFromPlayerOrPlayerPet = true
            if kinds.boss then filters.isBossAura = false end
            if kinds.dispel then filters.excludeDispelTypes = DISPEL end
        end
    elseif cfg.source == "selfdebuff" then
        -- a chosen debuff on you, whoever cast it ("Only mine" is off unless set)
        if cfg.mineOnly == true then filters.isFromPlayerOrPlayerPet = true end
    elseif cfg.mineOnly ~= false then
        -- your own only: the PLAYER filter string, and the aura's own flag on top
        filters.isFromPlayerOrPlayerPet = true
    end
    local layout
    if s.display == "icons" then
        -- icons flow along a row and wrap (the row length is set on the container).
        -- Every group holds one icon: elementSpacing is added after each icon
        -- and groupSpacing again before the next group, so both would count
        -- between two neighbours (AnchorUtil.ApplyFlowLayout). One gap only:
        -- elementSpacing (it also works for a zero or negative gap).
        layout = {
            forceNewLine = false,
            lineSpacing = NS.IconGap(s),
            groupLineSpacing = NS.IconGap(s),
            groupSpacing = 0,
            elementSpacing = NS.IconGap(s),
            elementWidth = (NS.IconDims(s)),
            elementHeight = select(2, NS.IconDims(s)),
            layoutIndex = i,
        }
        if not NS.IconColumns(s) then
            -- Rows: the gap between two rows (and to the next container, K.Place)
            -- lives inside each row's cell, not in an anchor offset, so a container
            -- with no icon takes no room (the game keeps it 1 high: the +1 here,
            -- taken back by the -1 line spacing and K.Place's one-unit offset).
            -- A container of n rows is n * (icon + gap) + 1 high. Every icon keeps
            -- its place; the button keeps its own size (the layout only uses
            -- elementHeight to space the rows, CustomAuraContainerFlowLayoutMixin).
            layout.elementHeight = math.max(0, layout.elementHeight + GapV(s, gid) + 1)
            layout.lineSpacing = -1
            layout.groupLineSpacing = -1
            if K.rows[gid] then
                -- one shared row: the same along the row, so a container with no
                -- icon takes no room and the next one starts right after the
                -- last icon (K.Place chains them one unit back)
                layout.elementWidth = math.max(0, layout.elementWidth + NS.IconGap(s) + 1)
                layout.elementSpacing = -1
                if count == 1 then
                    -- (T-782) the gap after this cell carries its share of the leftover pixels (K.RowGapExtra); the
                    -- measuring clones get the same options, so the centring measures the same widths
                    local plan = K.rows[gid]
                    local pos = (plan.nOwn or 0) + i + (unit == "target" and plan.n.player or 0)
                    layout.elementWidth = layout.elementWidth + K.RowGapExtra(s, plan, pos)
                end
            elseif count == 1 then
                -- (T-780) match width: each icon is a group of its own, so each group's elementSpacing (the gap AFTER its
                -- icon) can carry the extra pixel(s) SyncOne left over (NS.IconExtra), the same ones our own icons get
                -- (NS.IconGapSum). The game's flow layout then lays out one icon size over a row that covers the anchor to
                -- the pixel. Settings only (the configured slot and the stored n), never a live aura count.
                local x = NS.IconExtra[s]
                if x then
                    local pos = (i - 1) % math.max(1, s.perRow or 8) + 1
                    layout.elementSpacing = layout.elementSpacing + NS.IconGapSum(s, pos, x.n) - NS.IconGapSum(s, pos - 1, x.n)
                end
            end
        else
            -- columns: the icons of a column are a gap and the room for the count apart
            layout.elementSpacing = GapV(s, gid)
            -- (T-782) match width: the gap between two columns is the lineSpacing of the group that starts the next
            -- column (the game wraps there, AnchorUtil.ApplyFlowLayout), so that group carries the column gap's share of
            -- the leftover pixels (n = the number of columns, as SyncOne). Every group holds one icon here.
            local x = NS.IconExtra[s]
            local per = math.max(1, s.perRow or 8)
            if x and count == 1 and i > 1 and (i - 1) % per == 0 then
                local c = (i - 1) / per
                local ex = NS.IconGapSum(s, c, x.n) - NS.IconGapSum(s, c - 1, x.n)
                layout.lineSpacing = layout.lineSpacing + ex
                layout.groupLineSpacing = layout.groupLineSpacing + ex
            end
        end
    else
        -- the same whole-pixel sizes as our own bars (Data.lua)
        local W, H, gap = NS.BarMetrics(s)
        layout = {
            forceNewLine = true,
            lineSpacing = gap,
            groupLineSpacing = gap,
            groupSpacing = 0,
            elementSpacing = 0,
            elementWidth = W,
            elementHeight = H,
            layoutIndex = i,
        }
    end
    return {
        maxFrameCount = count,
        candidateFilters = filters,
        -- (T-648) the group this key serves NOW (a reused box changes group; K.keyGid is set by Configure)
        initializeFrame = function(button) InitGroupButton(button, key, K.keyGid[key] or gid, count) end,
        layout = layout,
    }
end

-- The corner a group's stack grows from: bars hang from the left edge,
-- icons from the side their rows grow away from; centred icons hang from the
-- middle ("" side), the container sizing itself to its icons.
local function Corner(s)
    if s.display == "icons" and NS.IconColumns(s) then
        -- columns: v may be "" (centred in the column)
        local h = s.growH == "LEFT" and "RIGHT" or "LEFT"
        local v = (s.growV == "UP" and "BOTTOM") or (s.growV == "CENTER" and "") or "TOP"
        return v, h
    end
    local v = (s.display == "icons" and s.growV or s.grow) == "UP" and "BOTTOM" or "TOP"
    local h = "LEFT"
    if s.display == "icons" then
        if s.growH == "LEFT" then h = "RIGHT" elseif s.growH == "CENTER" then h = "" end
    end
    return v, h
end

-- the container's own flow settings for a group's display
local function ApplyFlow(f, s, gid, unit)
    local Dir = AnchorUtil.FlowDirection
    local v, h = Corner(s)
    -- the flow layout has no centring: a centred group lays its icons out from
    -- the left, and the container itself is centred (K.Place)
    local cols = s.display == "icons" and NS.IconColumns(s)
    local Axis = AnchorUtil.FlowLayoutAxis
    if Axis and f.SetFlowLayoutAxis then
        f:SetFlowLayoutAxis(cols and Axis.Vertical or Axis.Horizontal)
    end
    f:SetFlowLayoutAnchorPoint((v == "" and "TOP" or v) .. (h == "" and "LEFT" or h))
    f:SetFlowLayoutGrowthDirection(h == "RIGHT" and Dir.Left or Dir.Right, v == "BOTTOM" and Dir.Up or Dir.Down)
    if s.display == "icons" then
        local per = math.max(1, s.perRow or 8)
        local iw, ih = NS.IconDims(s)
        -- a line runs across (rows) or down (columns)
        -- Blizzard adds size and gap one after the other and tests with a strict
        -- ">": sizes are whole pixels times a fractional pixel size, so the same
        -- length can come out a hair larger there and wrap the last icon of a
        -- full line. Half a screen pixel of slack (never room for another icon).
        local plan = gid and K.rows[gid]
        if plan and unit then
            -- one shared row: cells are (icon + gap + 1) wide, one unit taken
            -- back between two; a line of n icons is n * (icon + gap) + 1 long
            f:SetFlowLayoutMaximumLineSize(K.RowLine(gid, plan, unit) * (iw + NS.IconGap(s)) + 1 + NS.IconGapSum(s, per - 1, per)
                + NS.PixelSize(UIParent) / 2)
        else
            -- (T-780) a full line also holds the extra pixels the gaps carry (rows only; columns have none here)
            f:SetFlowLayoutMaximumLineSize(per * (cols and ih or iw) + (per - 1) * (cols and GapV(s, gid) or NS.IconGap(s))
                + (cols and 0 or NS.IconGapSum(s, per - 1, per)) + NS.PixelSize(UIParent) / 2)
        end
    else
        f:SetFlowLayoutMaximumLineSize(nil)
    end
end

local function Filter(unit, cfg)
    if cfg.source == "selfdebuff" then
        -- harmful auras on you, from anyone (the aura group has its own filter string)
        return cfg.mineOnly == true and "HARMFUL|PLAYER" or "HARMFUL"
    end
    local f = K.FILTER[unit]
    if cfg.mineOnly ~= false then f = f .. "|PLAYER" end
    return f
end

-- (T-493 L3) The group adds of a rebuild, queued and run in slices (defined in Sources/Container/Stage.lua).
-- S.QueueAdd(holder, isClone, i, cfg) returns true when the add was queued (out of combat, not the first frame of the load),
-- false when the caller must add the group now. holder.pend counts the holder's queued adds. It is looked up at run time:
-- Stage.lua loads after this file and sets it (S.QueueAdd).

-- (T-511) K.Apply configures every container (ApplyFlow: the container's own flow settings) and then ends with
-- K.StyleAll, which used to set the same flow again. S.applyN numbers the Apply; a holder that got its flow in this
-- Apply says so (holder.flowAt); the StyleAll at the end of that very Apply (flowFreshN) skips the repeat: same
-- style, same plan, same call, nothing in between. Every other StyleAll sets the flow as before.
S.applyN = 0

-- Point every aura group of one container at the bars that want it.
local function Configure(box, list)
    local f, gid, unit = box.frame, box.gid, box.unit
    local kgid = box.kgid or gid        -- (T-648) the keys keep the group id the box was made for
    if #list > 0 then SetBoxShown(box, true) end        -- (T-452) shown before its groups are set up
    ApplyFlow(f, NS.StyleOf(gid), gid, unit)
    box.flowAt = S.applyN
    box.lsig = box.lsig or {}
    for i, cfg in ipairs(list) do
        local key = Key(kgid, unit, i)
        K.cfgOf[key] = cfg
        K.keyGid[key] = gid
        local opts = GroupOptions(gid, unit, i, cfg, kgid)
        box.lsig[key] = nil
        local t0, kb0 = dps(), heapKB("count")      -- (T-490 S0.3)
        if i > box.made then
            -- (T-493) a new group: queued for a later frame (its Set* and layout signature come with the add)
            if not S.QueueAdd(box, false, i, cfg) then
                f:AddAuraGroup(key, Filter(unit, cfg), opts)
                box.made = i
                ColdNote(unit, "add", t0, kb0)
                box.lsig[key] = LayoutSig(gid, i)
            end
        else
            f:SetAuraGroupFilterString(key, Filter(unit, cfg))
            f:SetAuraGroupCandidateFilters(key, opts.candidateFilters)
            f:SetAuraGroupLayout(key, opts.layout)
            f:SetAuraGroupEnabled(key, true)
            ColdNote(unit, "set", t0, kb0)
            -- the layout just given: K.StyleAll need not set it again
            box.lsig[key] = LayoutSig(gid, i)
        end
    end
    -- groups are never removed (Blizzard keeps their frames); spare ones sleep
    for i = #list + 1, box.made do
        local key = Key(kgid, unit, i)
        K.cfgOf[key] = nil
        f:SetAuraGroupEnabled(key, false)
    end
    box.used = #list
    if #list == 0 then SetBoxShown(box, false) end      -- (T-452) nothing in it: hidden, its events off
    -- (T-452) back from hidden: its auras are fetched again once its groups are set. (T-493) With adds still queued
    -- the refetch waits for the last of them (the stage runner does it)
    if (box.pend or 0) == 0 then Refetch(box) end
    return true
end

-- shared with the other Sources/Container files (they alias what they use at load)
S.Build, S.BindTime, S.BindName, S.StylePandemic = Build, BindTime, BindName, StylePandemic
S.ApplyFlow, S.Filter, S.GroupOptions, S.LayoutSig, S.ButtonSig = ApplyFlow, Filter, GroupOptions, LayoutSig, ButtonSig
S.Corner, S.GapV, S.LateBuildBare, S.BeginPass, S.EndPass = Corner, GapV, LateBuildBare, BeginPass, EndPass
S.Configure = Configure
