local TC2, C, L, _ = unpack(select(2, ...))

-----------------------------
-- VARIABLES
-----------------------------
-- upvalues
local _G        = _G
local select    = _G.select
local unpack    = _G.unpack
local type      = _G.type
local floor     = _G.math.floor
local min       = _G.math.min
local max       = _G.math.max
local format    = _G.string.format
local strsub    = _G.string.sub
local strmatch  = _G.string.match

local pairs     = _G.pairs
local tinsert   = _G.table.insert
local sort      = _G.table.sort
local wipe      = _G.table.wipe

local GetTime               = _G.GetTime
local GetNumGroupMembers    = _G.GetNumGroupMembers
local GetNumSubgroupMembers = _G.GetNumSubgroupMembers
local GetPartyAssignment    = _G.GetPartyAssignment
local UnitGroupRolesAssigned = _G.UnitGroupRolesAssigned
local GetInstanceInfo       = _G.GetInstanceInfo
local IsInRaid              = _G.IsInRaid
local IsEncounterInProgress = _G.IsEncounterInProgress
local UnitAffectingCombat   = _G.UnitAffectingCombat
local UnitClass             = _G.UnitClass
local UnitExists            = _G.UnitExists
local UnitIsFriend          = _G.UnitIsFriend
local UnitCanAssist         = _G.UnitCanAssist
local UnitIsPlayer          = _G.UnitIsPlayer
local UnitName              = _G.UnitName
local UnitReaction          = _G.UnitReaction
local UnitIsUnit            = _G.UnitIsUnit
local UnitGUID              = _G.UnitGUID
local issecretvalue         = _G.issecretvalue
local GetShapeshiftForm     = _G.GetShapeshiftForm
local GetSpecialization     = C_SpecializationInfo and C_SpecializationInfo.GetSpecialization or _G.GetSpecialization

local screenWidth           = floor(GetScreenWidth() * UIParent:GetEffectiveScale())
local screenHeight          = floor(GetScreenHeight() * UIParent:GetEffectiveScale())

local lastCheckStatusTime   = 0
local callCheckStatus       = false

local lastUpdateSizeTime    = 0
local scheduleUpdateSize    = nil

local announcedOutdated     = false
local announcedIncompatible = false

local lastWarnPercent       =  100
local lastWarnTime          = 0
local lastTankWarnPercent   = 100
local lastTankWarnTime      = 0
local lastPlayerThreat, lastTankThreat, lastTank
local currentThreatOfLastTank = 0
local currentTank

local currentEncounterName  = nil -- mainline only, used for the target list filter

-- threat per second tracking
-- [targetGUID] = {lastUpdate = time, units = {[unitGUID] = {value, tps, startTime, startValue, lastAction}}}
-- .current tracks the selected target independently, including when its GUID is secret
local threatHistory         = {}
local TPS_WINDOW            = 4 -- seconds of averaging for TPS, also drops stale history

local FACTION_BAR_COLORS    = _G.FACTION_BAR_COLORS
local RAID_CLASS_COLORS     = (_G.CUSTOM_CLASS_COLORS or _G.RAID_CLASS_COLORS)

-- mainline (retail) and forever clients restrict enemy unit data (secret values), so some name based features are disabled there
local isMainline            = WOW_PROJECT_ID == WOW_PROJECT_MAINLINE
-- forever uses the mainline api, but dual spec instead of specializations (spec role is always damager)
local isForever             = WOW_PROJECT_ID == WOW_PROJECT_CAMELOT


-- other
TC2.commPrefix = "TC2"
TC2.bars = {}
TC2.threatData = {}
TC2.colorFallback = {}
TC2.numGroupMembers = 0
TC2.playerName = ""
TC2.playerClass = ""
TC2.playerTarget = ""

local AceComm = LibStub("AceComm-3.0")
AceComm:Embed(TC2)

local LSM = LibStub("LibSharedMedia-3.0")
-- Register some media

LSM:Register("sound", "You Will Die!", 546633) 
LSM:Register("sound", "TC2: Bell", 566564)
LSM:Register("sound", "Yogg Laughing", 564859)
LSM:Register("sound", "Omen: Aoogah!", [[Interface\AddOns\ThreatClassic2\aoogah.ogg]])
LSM:Register("font", "NotoSans SemiCondensedBold", [[Interface\AddOns\ThreatClassic2\media\NotoSans-SemiCondensedBold.ttf]])
LSM:Register("font", "Standard Text Font", _G.STANDARD_TEXT_FONT) -- register so it's usable as a default in config
LSM:Register("statusbar", "TC2 Default", [[Interface\ChatFrame\ChatFrameBackground]]) -- register so it's usable as a default in config
LSM:Register("statusbar", "Minimalist", "Interface\\AddOns\\ThreatClassic2\\media\\Minimalist")
LSM:Register("border", "TC2 Default", [[Interface\ChatFrame\ChatFrameBackground]]) -- register so it's usable as a default in config


local SoundChannels = {
    ["Master"] = L.soundChannel_master,
    ["SFX"] =  L.soundChannel_sfx,
    ["Ambience"] =  L.soundChannel_ambience,
    ["Music"] = L.soundChannel_music
}

--local UnitThreatSituation = _G.UnitThreatSituation
local UnitDetailedThreatSituation = _G.UnitDetailedThreatSituation

-----------------------------
-- FUNCTIONS
-----------------------------

local function CreateEdgeBackdrop(parent, cfg)
    local f = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate")
    f:SetPoint("TOPLEFT", parent, "TOPLEFT", -cfg.inset, cfg.inset)
    f:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", cfg.inset, -cfg.inset)
    -- Backdrop Settings
    local edgeBackdrop = {
        edgeFile = LSM:Fetch("border", cfg.edgeTexture),
        edgeSize = cfg.edgeSize,
        insets = {
            left = cfg.inset,
            right = cfg.inset,
            top = cfg.inset,
            bottom = cfg.inset,
        },
    }
    f:SetBackdrop(edgeBackdrop)
    f:SetBackdropColor(0, 0, 0, 0) -- hide backdrop area. this is just for the edge
    f:SetBackdropBorderColor(unpack(cfg.edgeColor))

    parent.edgeBackdrop = f
end

local function CreateFS(parent)
    local fs = parent:CreateFontString(nil, "ARTWORK")
    fs:SetFont(LSM:Fetch("font", C.font.name), C.font.size, C.font.style)
    return fs
end

local function CreateStatusBar(parent, header)
    -- StatusBar
    local bar = CreateFrame("StatusBar", nil, parent, BackdropTemplateMixin and "BackdropTemplate")
    bar:SetMinMaxValues(0, 100)
    -- Backdrop
    local backdrop = {
        bgFile = LSM:Fetch("statusbar", C.backdrop.texture),
        tile = C.backdrop.tile,
        tileSize = C.backdrop.tileSize,
        insets = {
            left = C.backdrop.inset,
            right = C.backdrop.inset,
            top = C.backdrop.inset,
            bottom = C.backdrop.inset,
        },
    }
    bar:SetBackdrop(backdrop)
    bar:SetBackdropColor(unpack(C.backdrop.color))
    bar:SetBackdropBorderColor(0, 0, 0, 0) -- no edge on regular backdrop
    -- Edge
    CreateEdgeBackdrop(bar, C.backdrop)

    if not header then
        -- ignite indicator
        bar.ignite = bar:CreateTexture(nil, "OVERLAY")
        bar.ignite:SetPoint("LEFT", bar, 4, 0)
        bar.ignite:SetTexture("Interface\\Icons\\Spell_Fire_Incinerate")
        bar.ignite:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        if C.igniteIndicator.makeRound then
            local mask = bar:CreateMaskTexture()
            mask:SetTexture([[Interface\CHARACTERFRAME\TempPortraitAlphaMask]], "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            mask:SetAllPoints(bar.ignite)
            bar.ignite:AddMaskTexture(mask)
        end
        -- Name
        bar.name = CreateFS(bar)
        bar.name:SetJustifyH("LEFT")
        -- Let the fontstring truncate long names within the available width.
        bar.name:SetWordWrap(false)
        -- Perc
        bar.perc = CreateFS(bar)
        bar.perc:SetJustifyH("RIGHT")
        -- Value
        bar.val = CreateFS(bar)
        bar.val:SetJustifyH("RIGHT")
        -- TPS
        bar.tps = CreateFS(bar)
        bar.tps:SetJustifyH("RIGHT")

        bar:Hide()
    end
    return bar
end

local function Compare(a, b)
    if a.threatPercent == b.threatPercent then
        return a.threatValue > b.threatValue
    end
    return a.threatPercent > b.threatPercent
end

local function NumFormat(v)
    if v > 1e10 then
        return (floor(v / 1e9)) .. "b"
    elseif v > 1e9 then
        return (floor((v / 1e9) * 10) / 10) .. "b"
    elseif v > 1e7 then
        return (floor(v / 1e6)) .. "m"
    elseif v > 1e6 then
        return (floor((v / 1e6) * 10) / 10) .. "m"
    elseif v > 1e4 then
        return (floor(v / 1e3)) .. "k"
    elseif v > 1e3 then
        return (floor((v / 1e3) * 10) / 10) .. "k"
    else
        return v
    end
end

-- true if the target list filter is disabled or the current target is in the list
local function FilterTarget()
    if not C.filter.useTargetList then return true end
    -- mainline unit names are secret values, so match the current encounter name instead
    if isMainline or isForever then
        -- IsEncounterInProgress guards against a stale name from a missed ENCOUNTER_END
        return currentEncounterName and IsEncounterInProgress() and C.filter.targetList[currentEncounterName]
    end
    return C.filter.targetList[UnitName(TC2.playerTarget)]
end

local function IsUnitMarkedTank(unit)
    if not unit or not UnitExists(unit) then return false end

    -- 1. Check if they are assigned as Main Tank by the Raid Leader (Works everywhere)
    if GetPartyAssignment and GetPartyAssignment("MAINTANK", unit) then
        return true
    end

    -- 2. Check if they selected the Tank role, when supported by the client.
    if UnitGroupRolesAssigned and UnitGroupRolesAssigned(unit) == "TANK" then
        return true
    end

    return false
end

local function DefaultUnitColor(unit)
    local colorUnit
    if UnitIsPlayer(unit) then
        colorUnit = RAID_CLASS_COLORS[select(2, UnitClass(unit))]
    else
        colorUnit = FACTION_BAR_COLORS[UnitReaction(unit, "player")]
    end
    -- safeguard, i.e. if requested unit is out of draw distance
    if colorUnit == nil then
        colorUnit = FACTION_BAR_COLORS[5]
    end
    colorUnit = {colorUnit.r, colorUnit.g, colorUnit.b, C.bar.alpha}
    return colorUnit
end

local function GetColor(unit, isTanking, hasActiveIgnite)
    if unit then
        if UnitIsUnit(unit, "player") then
            if C.customBarColors.playerEnabled then
                return C.customBarColors.playerColor
            elseif isTanking and C.customBarColors.activeTankEnabled then
                return C.customBarColors.activeTankColor
            elseif IsUnitMarkedTank(unit) and C.customBarColors.offTankEnabled then
                return C.customBarColors.offTankColor
            elseif hasActiveIgnite and C.customBarColors.igniteEnabled then
                return C.customBarColors.igniteColor
            else
                return DefaultUnitColor(unit)
            end
        else
            if isTanking and C.customBarColors.activeTankEnabled then
                return C.customBarColors.activeTankColor
            elseif IsUnitMarkedTank(unit) and C.customBarColors.offTankEnabled then
                return C.customBarColors.offTankColor
            elseif hasActiveIgnite and C.customBarColors.igniteEnabled then
                return C.customBarColors.igniteColor
            elseif C.customBarColors.otherUnitEnabled then
                return C.customBarColors.otherUnitColor
            else
                return DefaultUnitColor(unit)
            end
        end
    else
        return TC2.colorFallback
    end
end

local function DesaturateColor(color, desaturationAmount)
    -- 1. Extract the RGBA values from the passed color table
    local r, g, b, a = color[1], color[2], color[3], color[4]
    
    -- Safety fallback if amount is nil
    local desat = desaturationAmount or 1.0 

    -- 2. Calculate Standard RGB Luminance
    local luminance = (r * 0.299) + (g * 0.587) + (b * 0.114)
    
    -- 3. Blend original color with the grayscale color
    r = r + (luminance - r) * desat
    g = g + (luminance - g) * desat
    b = b + (luminance - b) * desat

    -- 4. Return new table so we don't permanently taint global class colors
    return {r, g, b, a}
end

local function DarkenColor(color, darkenAmount)
    -- 1. Extract the RGBA values from the passed color table
    local r, g, b, a = color[1], color[2], color[3], color[4]

    -- Safety fallback if amount is nil
    local darken = darkenAmount or 1.0 

    -- 2. darken color
    r = r * (1- darken)
    g = g * (1- darken)
    b = b * (1- darken)

    -- 3. Return new table so we don't permanently taint global class colors
    return {r, g, b, a}
end

local function FadeBarBackdrop(bar, fadeAmount)
    local r,g,b,a = unpack(C.backdrop.color)
    bar:SetBackdropColor(r,g,b, a * (1-fadeAmount))
    r,g,b,a = unpack(C.backdrop.edgeColor)
    bar.edgeBackdrop:SetBackdropBorderColor(r,g,b, a * (1-fadeAmount))
end

local function FindAuraByNameCompat(auraName, unit, filter)
    if not auraName then
        return nil
    end

    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        for index = 1, 255 do
            local aura = C_UnitAuras.GetAuraDataByIndex(unit, index, filter)
            if not aura then
                return nil
            end
            if aura.name == auraName then
                return aura
            end
        end
    end

    if AuraUtil and AuraUtil.FindAuraByName then
        local name, icon, applications, dispelName, duration, expirationTime, sourceUnit =
            AuraUtil.FindAuraByName(auraName, unit, filter)
        if name then
            return {
                name = name,
                icon = icon,
                applications = applications,
                dispelName = dispelName,
                duration = duration,
                expirationTime = expirationTime,
                sourceUnit = sourceUnit,
            }
        end
    end
end

function TC2:UpdateThreatBars()
    -- sort the threat table
    sort(self.threatData, Compare)
    if C.bar.count == 0 then
        return
    end
    local playerIncluded = false

    -- ignite
    local igniteOwner = nil
    local hasActiveIgnite = false
    if WOW_PROJECT_ID == WOW_PROJECT_CLASSIC and (C.bar.showIgniteIndicator or C.customBarColors.igniteEnabled) then
        local igniteName = C_Spell.GetSpellName(12848)
        if igniteName then
            local igniteAura = FindAuraByNameCompat(igniteName, TC2.playerTarget, "HARMFUL")
            igniteOwner = igniteAura and igniteAura.sourceUnit
        end
    end

    -- prepare for pull aggro bar
    local tankData = nil
    local playerData = nil
    for _, data in pairs(self.threatData) do
        if data then
            if data.isTanking then
                tankData = data
            end
            if data.isPlayer then
                playerData = data
            end
        end
        if tankData and playerData then
            break
        end
    end
    local offset = 0
    -- show the pull aggro bar if there is a tank that isn't the player
    local playerIsNotTanking = not playerData or not playerData.isTanking -- short circuit guards against nil
    local showPullAggrobar = C.bar.showPullAggroBar and tankData and playerIsNotTanking 
    if showPullAggrobar then
        offset = 1 -- shift other bars
    end
    -- update view
    for i = 1 + offset, C.bar.count do
        -- get values out of table
        local data = self.threatData[i-offset]
        local bar = self.bars[i]
        if data and data.threatValue > 0 then
            if data.isPlayer then
                playerIncluded = true
            end

            if igniteOwner and UnitIsUnit(igniteOwner, data.unit) then
                bar.ignite:Show()
                bar.name:SetPoint("LEFT", bar, 5+C.igniteIndicator.size, 0)
                hasActiveIgnite = true
            else
                bar.ignite:Hide()
                bar.name:SetPoint("LEFT", bar, 4, 0)
                hasActiveIgnite = false
            end
            bar.name:SetText(UnitName(data.unit) or UNKNOWN)
            bar.val:SetText(NumFormat(data.threatValue))
            bar.perc:SetText(floor(data.threatPercent + 0.5).."%") -- floor(x + 0.5) is lua's missing round()
            bar.tps:SetText(data.tps and NumFormat(floor(data.tps + 0.5)) or "-")
            bar:SetValue(data.threatPercent)
            local color = GetColor(data.unit, data.isTanking, hasActiveIgnite)
            if (C.filter.yourself or not data.isPlayer) and C.filter.outOfMelee.color and data.outOfMeleeRange and FilterTarget() then
                if C.filter.outOfMelee.overwriteColorEnabled then
                    color = C.filter.outOfMelee.overwriteColor
                end
                color = DesaturateColor(color, C.filter.outOfMelee.desaturate)
                color = DarkenColor(color, C.filter.outOfMelee.darken)
                color[4] = color[4] * (1-C.filter.outOfMelee.fade)
                FadeBarBackdrop(bar, C.filter.outOfMelee.fade)
            else
                FadeBarBackdrop(bar, 0)
            end
            bar:SetStatusBarColor(unpack(color))

            bar:Show()
        else
            bar:Hide()
        end
    end

    -- overwrite last bar if player wasn't included above
    if not playerIncluded and playerData then
        local data = playerData
        if data.threatValue > 0 then
            local bar = self.bars[C.bar.count]
            if igniteOwner and UnitIsUnit(igniteOwner, data.unit) then
                bar.ignite:Show()
                bar.name:SetPoint("LEFT", bar, 5+C.igniteIndicator.size, 0)
                hasActiveIgnite = true
            else
                bar.ignite:Hide()
                bar.name:SetPoint("LEFT", bar, 4, 0)
                hasActiveIgnite = false
            end
            bar.name:SetText(UnitName(data.unit) or UNKNOWN)
            bar.val:SetText(NumFormat(data.threatValue))
            bar.perc:SetText(floor(data.threatPercent + 0.5).."%")  -- floor(x + 0.5) is lua's missing round()
            bar.tps:SetText(data.tps and NumFormat(floor(data.tps + 0.5)) or "-")
            bar:SetValue(data.threatPercent)
            local color = GetColor(data.unit, data.isTanking, hasActiveIgnite)
            -- this only runs for the player
            if C.filter.yourself and C.filter.outOfMelee.color and data.outOfMeleeRange and FilterTarget() then
                if C.filter.outOfMelee.overwriteColorEnabled then
                    color = C.filter.outOfMelee.overwriteColor
                end
                color = DesaturateColor(color, C.filter.outOfMelee.desaturate)
                color = DarkenColor(color, C.filter.outOfMelee.darken)
                color[4] = color[4] * (1-C.filter.outOfMelee.fade)
                FadeBarBackdrop(bar, C.filter.outOfMelee.fade)
            else
                FadeBarBackdrop(bar, 0)
            end
            bar:SetStatusBarColor(unpack(color))
            bar:Show()
        end
    end

    -- add pull aggrobar
    if showPullAggrobar then
        local bar = self.bars[1]
        
        -- If no playerData exists, we safely default to false (melee) for a stricter 110% warning
        local isOutOfMelee = playerData and playerData.outOfMeleeRange or false
        local playerThreat = (playerData and playerData.threatValue) or 0
        local currentThreatPercent = (playerData and playerData.threatPercent) or 0
        
        -- Calculate the exact threat value needed to pull (110% melee, 130% ranged)
        local pullAggroThreatValue = tankData.threatValue * (isOutOfMelee and 1.3 or 1.1)
        -- the player can be above the pull threshold without having aggro
        local isAboveThreshold = pullAggroThreatValue < playerThreat
        local threatRequired = max(0, pullAggroThreatValue - playerThreat)
        
        local isAbsolute = (C.bar.pullAggroBarPercentage == "ABSOLUTE")
        local threatPercentageRequired = 100 -- Default to >99 for relative division by zero
        
        if isAbsolute then
            -- ABSOLUTE: Simple subtraction based on the user's raw vs scaled setting
            local targetPercent = 100 -- Base target if threat is scaled
            
            if C.general.rawPercent then
                targetPercent = isOutOfMelee and 130 or 110
            end
            
            threatPercentageRequired = max(0, targetPercent - currentThreatPercent)
        else
            -- RELATIVE: Percentage relative to the player's current threat
            if playerThreat > 0 then
                threatPercentageRequired = (threatRequired / playerThreat) * 100
            end
        end

        bar.ignite:Hide()
        bar.name:SetPoint("LEFT", bar, 4, 0)
        bar.name:SetText(C.bar.pullAggroBarText)
        -- time to aggro: the pull threshold moves with the tank's threat, so the player
        -- closes the gap at their TPS minus the tank's TPS times the pull factor
        local timeToAggro = ""
        if C.bar.pullAggroBarTimeToAggro and not isAboveThreshold and playerData and playerData.tps and tankData.tps then
            local closingRate = playerData.tps - tankData.tps * (isOutOfMelee and 1.3 or 1.1)
            -- hidden when not catching up or 100s and above
            local seconds = closingRate > 0 and floor(threatRequired / closingRate + 0.5)  -- floor(x + 0.5) is lua's missing round()
            if seconds and seconds < 100 then
                timeToAggro = seconds.."s"
            end
        end
        bar.tps:SetText(timeToAggro)
        local suffix = isAbsolute and "p " or "%"

        bar.val:SetText("+"..NumFormat(floor(threatRequired + 0.5)))  -- floor(x + 0.5) is lua's missing round()
        if threatPercentageRequired > 99 then
            bar.perc:SetText(">99" .. suffix)
        else
            bar.perc:SetText("+"..floor(threatPercentageRequired + 0.5)..suffix)  -- floor(x + 0.5) is lua's missing round()
        end
        
        if C.bar.pullAggroBarGrow then
            bar:SetValue(math.max(0, 100-threatPercentageRequired))
        else
            bar:SetValue(100)
        end
        
        bar:SetStatusBarColor(unpack(C.bar.pullAggroBarColor))
        bar:Show()
    end
end

local function CheckVisibility()
    local instanceType = select(2, GetInstanceInfo())
    local hide = C.general.hideAlways or
        (C.general.hideOOC and not UnitAffectingCombat("player")) or
        (C.general.hideSolo and TC2.numGroupMembers == 0) or
        (C.general.hideInPVP and (instanceType == "arena" or instanceType == "pvp")) or
        (C.general.hideOpenWorld and instanceType == "none")

    if hide then
        return TC2.frame:Hide()
    else
        return TC2.frame:Show()
    end
end

-- returns the unit's TPS against the given target
-- the window ramps up from the first threat generated: a cumulative average until
-- TPS_WINDOW worth of data exists, an exponential moving average afterwards. that way
-- the value is useful from the first hit on and does not depend on the update interval.
-- nothing but generated threat starts the average, so acquiring a target does not
-- turn idle time into a bogus rate
local function UpdateTPSHistory(target, unitGUID, threatValue, now)
    target.lastUpdate = now

    local h = target.units[unitGUID]
    if not h then
        -- only a baseline so far, the unit is idle until it actually generates threat
        target.units[unitGUID] = {value = threatValue, lastAction = now, tps = 0}
        return 0
    end

    if threatValue < h.value then
        -- threat dropped (feign death, threat reset, ...) -> restart from the new baseline
        h.value      = threatValue
        h.lastAction = now
        h.startTime  = nil
        h.tps        = 0
        return 0
    end

    local gained   = threatValue - h.value
    local interval = now - h.lastAction

    -- only generated threat advances the average. updates without new threat must not
    -- enter it, otherwise the measured rate would depend on how often we look
    -- (updateFreq, 200ms by default, in targettarget mode). interval <= 0 means another
    -- gain in the same frame, it rolls into the next measurement
    if gained > 0 and interval > 0 then
        if h.startTime and interval >= TPS_WINDOW then
            -- a full window without threat -> the burst ended, average from scratch
            h.startTime = nil
            h.tps       = 0
        end
        if not h.startTime then
            -- first threat after being idle, the ramp up starts here
            h.startTime  = now
            h.startValue = h.value
        end

        local elapsed = now - h.startTime
        if elapsed < TPS_WINDOW then
            -- cumulative average while the window grows towards TPS_WINDOW. the first
            -- second counts as a full second, so an opener reads as its own threat
            -- instead of spiking on a tiny interval
            h.tps = (threatValue - h.startValue) / max(1, elapsed)
        else
            -- exponential moving average over the interval between threat gains
            h.tps = h.tps + (gained / interval - h.tps) * min(1, interval / TPS_WINDOW)
        end
        h.value      = threatValue
        h.lastAction = now
    end

    -- the rate holds for a GCD after the last threat gain and then fades out towards
    -- TPS_WINDOW, so a unit that stops generating threat winds down to 0 instead of
    -- freezing on its last value. the fade only depends on the time since that gain,
    -- never on how often we look, so it reads the same in event driven and in
    -- targettarget mode
    local fade = (TPS_WINDOW - (now - h.lastAction)) / (TPS_WINDOW - 1.5)
    return h.tps * max(0, min(1, fade))
end

local function UpdateTPS(targetGUID, unitGUID, threatValue)
    local secretTarget = issecretvalue and issecretvalue(targetGUID)
    if not unitGUID or (not secretTarget and not targetGUID) then return nil end

    local now = GetTime()
    if not threatHistory.current then
        threatHistory.current = {units = {}}
    end
    -- Always carry current history along, so a GUID becoming secret mid-target
    -- does not interrupt TPS. It starts fresh on each target change.
    local currentTPS = UpdateTPSHistory(threatHistory.current, unitGUID, threatValue, now)
    if secretTarget then return currentTPS end

    local target = threatHistory[targetGUID]
    if not target then
        target = {units = {}}
        threatHistory[targetGUID] = target
    end
    return UpdateTPSHistory(target, unitGUID, threatValue, now)
end

local function UpdateThreatData(unit)
    if not UnitExists(unit) then return end
    local isTanking, _, threatPercent, rawThreatPercent, threatValue = UnitDetailedThreatSituation(unit, TC2.playerTarget)

    if isTanking then
        -- this fixes wonky returns from the API. regular threatPercent should be working correctly, but just in case...
        rawThreatPercent = 100
        threatPercent = 100
    end

    local outOfMeleeRange = rawThreatPercent and threatPercent > 0 and rawThreatPercent / threatPercent > 1.2
    local isPlayer = UnitIsUnit(unit, "player")

    -- mainline threat values are already 1 damage = 1 threat
    if threatValue and C.general.downscaleThreat and not (isMainline or isForever) then
        threatValue = math.floor(threatValue / 100)
    end

    -- Collect tank threat before display filtering, using the same scale as the player row.
    if unit == lastTank then currentThreatOfLastTank = threatValue or 0 end
    if isTanking then currentTank = {unit = unit, threatValue = threatValue or 0} end

    -- filtered units are also excluded from warnings
    if C.filter.yourself or not isPlayer then
        -- target list disabled or target in filter targetlist
        if FilterTarget() then
            -- melee range filter; threatPercent > 0 to avoid divison by zero on fucked up api response
            if C.filter.outOfMelee.hide and outOfMeleeRange then
                return
            end
        end
    end

    local tps = nil
    if C.bar.showTPS then
        -- a nil threatValue means the unit is not on the threat table (yet), which is the
        -- same as 0 threat and matches the value stored in the row below
        tps = UpdateTPS(UnitGUID(TC2.playerTarget), UnitGUID(unit), threatValue or 0)
    end

    tinsert(TC2.threatData, {
        unit            = unit,
        isPlayer        = isPlayer,
        threatPercent   = (C.general.rawPercent and rawThreatPercent or threatPercent) or 0, -- displayed percentage
        scaledPercent   = threatPercent, -- used for warnings, nil if not on the threat table
        rawThreatPercent = rawThreatPercent,
        threatValue     = threatValue or 0,
        tps             = tps,
        isTanking       = isTanking or false,
        outOfMeleeRange = outOfMeleeRange
    })
end

local function UpdatePlayerTarget()
    -- reset warnings on target change
    lastWarnPercent = 100
    lastTankWarnPercent = 100
    lastPlayerThreat, lastTankThreat, lastTank = nil, nil, nil

    -- drop stale TPS histories, but keep recently updated ones
    -- so quick target swapping doesn't lose the smoothed values
    local now = GetTime()
    for targetGUID, target in pairs(threatHistory) do
        if now - target.lastUpdate > TPS_WINDOW then
            threatHistory[targetGUID] = nil
        end
    end

    -- mainline returns secret threat values for targettarget
    if isMainline or isForever then
        TC2.playerTarget = "target"
        return
    end

    if UnitExists("target") and (not UnitIsFriend("player", "target") or ((UnitReaction("player", "target") or 0) <= 4 and not UnitCanAssist("player", "target"))) then
        TC2.playerTarget = "target"
    elseif UnitExists("targettarget") and (not UnitIsFriend("player", "targettarget") or ((UnitReaction("player", "targettarget") or 0) <= 4 and not UnitCanAssist("player", "targettarget"))) then
        TC2.playerTarget = "targettarget"
    else
        TC2.playerTarget = "target"
    end
end

local function CheckStatus()
    lastCheckStatusTime = GetTime()
    callCheckStatus = false
    if C.frame.test then return end

    CheckVisibility()

    -- A previous tank that is no longer present has zero threat.
    currentThreatOfLastTank, currentTank = 0, nil
    if UnitExists(TC2.playerTarget) then
        -- wipe
        wipe(TC2.threatData)

        if IsInRaid() then
            for i = 1, TC2.numGroupMembers do
                UpdateThreatData(TC2.raidUnits[i])
                UpdateThreatData(TC2.raidPetUnits[i])
            end
        else
            if TC2.numGroupMembers > 0 then
                for i = 1, TC2.numGroupMembers do
                    UpdateThreatData(TC2.partyUnits[i])
                    UpdateThreatData(TC2.partyPetUnits[i])
                end
            end
            -- solo / party player & pet units
            UpdateThreatData("player")
            UpdateThreatData("pet")
        end

        TC2:UpdateThreatBars()
        TC2:CheckDamageWarning()
        TC2:CheckTankWarning()

        -- set header unit name
        -- the fontstring clips long names. this also works with secret values on mainline
        local targetName = (": " .. UnitName(TC2.playerTarget)) or ""
        TC2.frame.header.text:SetText(format("%s%s", L.gui_threat, targetName))
    else
        -- no stale data for repeating warnings
        wipe(TC2.threatData)
        lastPlayerThreat, lastTankThreat, lastTank = nil, nil, nil
        -- clear header text of unit name
        TC2.frame.header.text:SetText(format("%s%s", L.gui_threat, ""))
        -- hide bars when no target
        for i = 1, 40 do
            TC2.bars[i]:Hide()
        end
    end
end

local function CheckStatusDeferred()
    callCheckStatus = true
end

-- Assigned role on Retail and Forever, with spec or stance/form/aura fallbacks.
-- Other Classic clients use defensive stance / bear form / righteous fury.
-- Forever tracks Righteous Fury out of combat when the aura is readable.
local playerHasRighteousFury = false

local function UpdateRighteousFury()
    if UnitAffectingCombat("player") then return end
    local spellID = 25780
    -- some situations can restrict auras even out of combat (e.g. pvp).
    -- Preserve the cached state when Righteous Fury itself cannot be read.
    if C_Secrets and C_Secrets.ShouldSpellAuraBeSecret and C_Secrets.ShouldSpellAuraBeSecret(spellID) then
        return
    end
    -- A lookup by spell ID avoids scanning other auras that may be secret.
    playerHasRighteousFury = C_UnitAuras.GetPlayerAuraBySpellID(spellID) ~= nil
end

local function IsTankSpecOrStance()
    if (isMainline or isForever) and UnitGroupRolesAssigned and UnitGroupRolesAssigned("player") == "TANK" then
        return true
    end
    if isMainline then
        local spec = GetSpecialization()
        if not spec then return false end
        local _, _, _, _, role = C_SpecializationInfo.GetSpecializationInfo(spec)
        return role == "TANK"
    elseif TC2.playerClass == "WARRIOR" then
        return GetShapeshiftForm() == 2
    elseif TC2.playerClass == "DRUID" then
        return GetShapeshiftForm() == 1
    elseif TC2.playerClass == "PALADIN" then
        if isForever then return playerHasRighteousFury end
        return FindAuraByNameCompat(C_Spell.GetSpellName(25780), "player", "HELPFUL") ~= nil
    end
    return false
end

local function GetPlayerThreatData()
    for _, data in pairs(TC2.threatData) do
        if data.isPlayer then return data end
    end
end

-- warns when the player's threat gets close to pulling aggro
function TC2:CheckDamageWarning(repeatCheck)
    if not (C.warnings.sound or C.warnings.flash) then return end
    -- minor optimization for repeatWarnings. the code below can't use this as a
    -- guarantee. as targettarget mode doesn't set the repeatCheck on interval based checks
    if repeatCheck and (not C.warnings.repeatWarning or GetTime() < lastWarnTime + C.warnings.cooldown) then return end

    local player = GetPlayerThreatData()
    if not player or not player.scaledPercent then return end

    if C.warnings.disableWhileTanking and IsTankSpecOrStance() then
        lastWarnPercent = 100
        return
    end

    -- this avoids reacting to bad threat percentages that can happen during taunt swaps.
    -- Blizzard API (at least in Forever) seems to update isTanking and threatPercentages
    -- immediately upon a taunt without updating the threatValue. E.g. if a player with 4k
    -- threatValue taunts this will briefly result in everyones threat percentage being
    -- calculated against 4k threatValue until the next threatValue update sets the tank to
    -- his real post-taunt threat. If the current tank had 10k threat and the player 5k threat
    -- this will briefly show the current tank at 250% and player at 125% until the new tanks
    -- threat value updates to 10k threat + whatever he did since the taunt.
    -- skip warning calculation: player threat and last tanks threat value didn't move.
    -- this means this is unlikely to be a real warning and likely some kind of threat manipulation
    -- that changed percentages without modifying threatValues. Thus we ignore percentage-only
    -- changes until either threat value changes.
    -- The player not generating threat when the last tank is losing threat though a threat
    -- reduction or threat wipe ability would still trigger a warning (lastTankThreat != currentThreatOfLastTank)
    -- and a real warning situation against the new tank will trigger on the next threatValue update
    -- Compare needs to happen before updating the prev values
    local skipWarningUpdate = lastPlayerThreat == player.threatValue and lastTankThreat == currentThreatOfLastTank
    lastPlayerThreat = player.threatValue
    lastTankThreat = currentTank and currentTank.threatValue or 0
    lastTank = currentTank and currentTank.unit
    -- Repeat checks now compare against the tank we just remembered.
    currentThreatOfLastTank = lastTankThreat
    -- we only skip if we're not already warning, so repeat warnings can still trigger
    -- worst case this will set an incorrect lastWarnPercent that corrects itself on the
    -- next threatValue update
    if skipWarningUpdate and lastWarnPercent < C.warnings.threshold then return end


    -- this always uses the scaled percentage to avoid edgecases of over 100% raw threat and then aggro
    local threatPercent = player.scaledPercent
    -- percentage is now above threshold and was below threshold before (or repeat is enabled)
    if threatPercent >= C.warnings.threshold and (C.warnings.repeatWarning or lastWarnPercent < C.warnings.threshold) and player.rawThreatPercent < 250 then
        lastWarnPercent = threatPercent
        if player.threatValue > C.warnings.minThreatAmount and GetTime() >= lastWarnTime + C.warnings.cooldown then
            lastWarnTime = GetTime()
            self:PlayWarning(C.warnings.sound, C.warnings.flash, C.warnings.soundFile, C.warnings.soundChannel)
        end
    -- percentage is below threshold -> reset lastWarnPercent
    elseif threatPercent < C.warnings.threshold then
        lastWarnPercent = threatPercent
    end
end

-- warns while the player has aggro when another unit gets close to pulling it
function TC2:CheckTankWarning(repeatCheck)
    if not (C.warnings.tankSound or C.warnings.tankFlash) then return end
    -- minor optimization for repeatWarnings. the code below can't use this as a
    -- guarantee. as targettarget mode doesn't set the repeatCheck on interval based checks
    if repeatCheck and (not C.warnings.tankRepeatWarning or GetTime() < lastTankWarnTime + C.warnings.tankCooldown) then return end

    local player = GetPlayerThreatData()
    if not player or not player.isTanking or (C.warnings.tankOnlyWhileTanking and not IsTankSpecOrStance()) then
        lastTankWarnPercent = 100
        return
    end

    -- highest scaled threat of all other units in the threat list
    local highest
    for _, data in pairs(TC2.threatData) do
        if not data.isPlayer and data.scaledPercent and (not highest or data.scaledPercent > highest.scaledPercent) then
            highest = data
        end
    end
    local threatPercent = highest and highest.scaledPercent or 0

    -- percentage is now above threshold and was below threshold before (or repeat is enabled)
    if threatPercent >= C.warnings.tankThreshold and (C.warnings.tankRepeatWarning or lastTankWarnPercent < C.warnings.tankThreshold) then
        lastTankWarnPercent = threatPercent
        if highest.threatValue > C.warnings.tankMinThreatAmount and GetTime() >= lastTankWarnTime + C.warnings.tankCooldown then
            lastTankWarnTime = GetTime()
            self:PlayWarning(C.warnings.tankSound, C.warnings.tankFlash, C.warnings.tankSoundFile, C.warnings.tankSoundChannel)
        end
    -- percentage is below threshold -> reset lastTankWarnPercent
    elseif threatPercent < C.warnings.tankThreshold then
        lastTankWarnPercent = threatPercent
    end
end

function TC2:PlayWarning(sound, flash, soundFile, soundChannel)
    if sound then PlaySoundFile(LSM:Fetch("sound", soundFile), soundChannel) end
    if flash then self:FlashScreen() end
end

function TC2:FlashScreen()
    if not self.FlashFrame then
        local flasher = CreateFrame("Frame", "Tc2FlashFrame")
        flasher:SetToplevel(true)
        flasher:SetFrameStrata("FULLSCREEN_DIALOG")
        flasher:SetAllPoints(UIParent)
        flasher:EnableMouse(false)
        flasher:Hide()
        flasher.texture = flasher:CreateTexture(nil, "BACKGROUND")
        flasher.texture:SetTexture("Interface\\FullScreenTextures\\LowHealth")
        flasher.texture:SetAllPoints(UIParent)
        flasher.texture:SetBlendMode("ADD")
        flasher:SetScript("OnShow", function(self)
            self.elapsed = 0
            self:SetAlpha(0)
        end)
        flasher:SetScript("OnUpdate", function(self, elapsed)
            elapsed = self.elapsed + elapsed
            if elapsed < 2.6 then
                local alpha = elapsed % 1.3
                if alpha < 0.2 then
                    self:SetAlpha(alpha / 0.2)
                elseif alpha < 0.79 then
                    self:SetAlpha(1 - (alpha - 0.2) / 0.6)
                else
                    self:SetAlpha(0)
                end
            else
                self:Hide()
            end
            self.elapsed = elapsed
        end)
        self.FlashFrame = flasher
    end

    self.FlashFrame:Show()
end

-----------------------------
-- UPDATE FRAME
-----------------------------
local function SetPosition(f)
    -- Save the actual position in unscaled screen units, including clamping.
    local scale = f:GetEffectiveScale()
    local parentScale = UIParent:GetEffectiveScale()
    local x = f:GetLeft() * scale - UIParent:GetLeft() * parentScale
    local y = f:GetTop() * scale - UIParent:GetTop() * parentScale
    C.frame.position = {"TOPLEFT", "UIParent", "TOPLEFT", x, y}
end

local function ApplyPosition(f)
    local position = C.frame.position
    local scale = f:GetEffectiveScale()
    f:ClearAllPoints()
    f:SetPoint(position[1], position[2], position[3], position[4] / scale, position[5] / scale)
end

local function OnDragStart(f)
    if not C.frame.locked then
        f = f:GetParent()
        f:StartMoving()
    end
end

local function OnDragStop(f)
    if not C.frame.locked then
        f = f:GetParent()
        f:StopMovingOrSizing()
        SetPosition(f)
        LibStub("AceConfigRegistry-3.0"):NotifyChange(TC2.addonName)
    end
end

local function UpdateSizeNow(f)
    lastUpdateSizeTime = GetTime()
    if scheduleUpdateSize then
        scheduleUpdateSize:Cancel()
        scheduleUpdateSize = nil
    end

    C.frame.width = f:GetWidth() - 2
    C.frame.height = f:GetHeight()

    TC2:SetBarCount()
    TC2:UpdateFrame()
end

local function UpdateSize(f)
    -- Rate limit updates while the user is resizing.
    if GetTime() < lastUpdateSizeTime + 0.01 then
        if not scheduleUpdateSize then
            scheduleUpdateSize = C_Timer.NewTimer(0.02, function()
                scheduleUpdateSize = nil
                UpdateSizeNow(f)
            end)
        end
    else
        UpdateSizeNow(f)
    end
end

local function OnResizeStart(f)
    TC2.frame.header:SetMovable(false)
    f = f:GetParent()
    SetPosition(f)
    ApplyPosition(f)

    -- Keep the top-left anchor fixed by limiting the resize to the available space.
    local scale = UIParent:GetEffectiveScale() / f:GetEffectiveScale()
    local _, _, _, bottomInset = f:GetClampRectInsets()
    local maxWidth = max(64 + 2, min(screenWidth + 2, UIParent:GetRight() * scale - f:GetLeft()))
    local maxHeight = max(10, min(screenHeight, f:GetTop() - UIParent:GetBottom() * scale + bottomInset))
    -- The rendered frame is two units wider than the configured width.
    if f.SetResizeBounds then -- WoW 10.0
        f:SetResizeBounds(64 + 2, 10, maxWidth, maxHeight)
    else
        f:SetMinResize(64 + 2, 10)
        f:SetMaxResize(maxWidth, maxHeight)
    end
    TC2.sizing = true
    f:RegisterEvent("GLOBAL_MOUSE_UP")
    f:SetScript("OnSizeChanged", UpdateSize)
    f:StartSizing("BOTTOMRIGHT")
end

local function FinishResize(f)
    if not TC2.sizing then return end

    f:UnregisterEvent("GLOBAL_MOUSE_UP")
    f:SetScript("OnSizeChanged", nil)
    TC2.sizing = false
    f:StopMovingOrSizing()
    UpdateSizeNow(f)
    LibStub("AceConfigRegistry-3.0"):NotifyChange(TC2.addonName)
end

local function OnResizeStop(f)
    FinishResize(f:GetParent())
end

local function UpdateFont(fs)
    fs:SetFont(LSM:Fetch("font", C.font.name), C.font.size, C.font.style)
    fs:SetVertexColor(unpack(C.font.color))
    fs:SetShadowOffset(C.font.shadow and 1 or 0, C.font.shadow and -1 or 0)
end

function TC2:SetBarCount()
    C.bar.count = min(floor(C.frame.height / (C.bar.height + C.bar.padding - 1)), 40)
end

function TC2:UpdateFrame()
    local frame = self.frame

    if not TC2.sizing then
        -- Include the attached header in the main frame's clamping rectangle.
        local topInset = C.frame.headerShow and not C.frame.growUp and C.bar.height or 0
        local bottomInset = C.frame.headerShow and C.frame.growUp and -C.bar.height or 0
        frame:SetClampRectInsets(0, 0, topInset, bottomInset)
        frame:SetClampedToScreen(not C.frame.locked)
        frame:SetSize(C.frame.width + 2, C.frame.height)
        frame:SetScale(C.frame.scale)
        ApplyPosition(frame)
        frame:SetFrameStrata(strsub(C.frame.strata, 3))

        if not C.frame.locked then
            frame:SetMovable(true)
            frame:SetResizable(true)

            frame.resize:Show()
            frame.resize:EnableMouse(true)
            frame.resize:SetMovable(true)
            frame.resize:RegisterForDrag("LeftButton")
            frame.resize:SetScript("OnDragStart", OnResizeStart)
            frame.resize:SetScript("OnDragStop", OnResizeStop)

            frame.header:SetMovable(true)
            frame.header:RegisterForDrag("LeftButton")
            frame.header:SetScript("OnDragStart", OnDragStart)
            frame.header:SetScript("OnDragStop", OnDragStop)
        else
            frame:SetMovable(false)
            frame:SetResizable(false)
            frame.resize:Hide()
            frame.resize:SetMovable(false)
            frame.header:SetMovable(false)
        end
    end

    -- Background
    frame.bg:SetAllPoints()
    frame.bg:SetVertexColor(unpack(C.frame.color))
    -- Header
    if C.frame.headerShow then
        frame.header:SetSize(C.frame.width + 2, C.bar.height)
        frame.header:SetStatusBarTexture(LSM:Fetch("statusbar", C.bar.texture))
        frame.header:ClearAllPoints()
        if C.frame.growUp then
            frame.header:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 0, 0)
        else
            frame.header:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 0, 0)
        end
        frame.header:SetStatusBarColor(unpack(C.frame.headerColor))

        frame.header:SetBackdropColor(0, 0, 0, 0)
        frame.header:SetBackdropBorderColor(0, 0, 0, 0)
        frame.header.edgeBackdrop:SetBackdropColor(0, 0, 0, 0)
        frame.header.edgeBackdrop:SetBackdropBorderColor(0, 0, 0, C.frame.headerColor[4]) -- adjust alpha for border

        frame.header.text:SetText(format("%s%s", L.gui_threat, ""))

        UpdateFont(frame.header.text)

        frame.header:Show()
    else
        frame.header:Hide()
    end

    self:UpdateBars()
end

function TC2:UpdateBars()
    -- get up-to-date backdrop and edgeBackdrop settings
    local backdrop = {
        bgFile = LSM:Fetch("statusbar", C.backdrop.texture),
        tile = C.backdrop.tile,
        tileSize = C.backdrop.tileSize,
        insets = {
            left = C.backdrop.inset,
            right = C.backdrop.inset,
            top = C.backdrop.inset,
            bottom = C.backdrop.inset,
        },
    }
    local edgeBackdrop = {
        edgeFile = LSM:Fetch("border", C.backdrop.edgeTexture),
        edgeSize = C.backdrop.edgeSize,
        insets = {
            left = C.backdrop.inset,
            right = C.backdrop.inset,
            top = C.backdrop.inset,
            bottom = C.backdrop.inset,
        },
    }
    for i = 1, 40 do
        if not self.bars[i] then
            self.bars[i] = CreateStatusBar(self.frame)
        end

        local bar = self.bars[i]
        if i > C.bar.count then
            bar:Hide()
        end

        bar:SetBackdrop(backdrop)
        bar:SetBackdropColor(unpack(C.backdrop.color))
        bar:SetBackdropBorderColor(0,0,0,0)
        bar.edgeBackdrop:SetBackdrop(edgeBackdrop)
        bar.edgeBackdrop:SetBackdropColor(0,0,0,0)
        bar.edgeBackdrop:SetBackdropBorderColor(unpack(C.backdrop.edgeColor))
        
        bar:ClearAllPoints()
        if i == 1 then
            if C.frame.growUp then
                bar:SetPoint("BOTTOMLEFT", self.frame, "BOTTOMLEFT", 0, 0)
            else
                bar:SetPoint("TOPLEFT", self.frame, "TOPLEFT", 0, 0)
            end
        else
            if C.frame.growUp then
                bar:SetPoint("BOTTOMLEFT", self.bars[i - 1], "TOPLEFT", 0, -C.bar.padding + 1)
            else
                bar:SetPoint("TOPLEFT", self.bars[i - 1], "BOTTOMLEFT", 0, -C.bar.padding + 1)
            end
        end
        bar:SetSize(C.frame.width + 2, C.bar.height)

        bar:SetStatusBarTexture(LSM:Fetch("statusbar", C.bar.texture))

        -- ignite
        bar.ignite:SetSize(C.igniteIndicator.size, C.igniteIndicator.size)
        bar.ignite:Hide()
        -- Name
        bar.name:SetPoint("LEFT", bar, 4, 0)
        UpdateFont(bar.name)
        UpdateFont(bar.val)
        UpdateFont(bar.perc)
        UpdateFont(bar.tps)

        -- handles show/hide and anchoring for all combinations of the three
        -- optional text elements, chained right to left: percentage, value, TPS
        local textElements = {
            {fontString = bar.perc, shown = C.bar.showThreatPercentage},
            {fontString = bar.val,  shown = C.bar.showThreatValue},
            {fontString = bar.tps,  shown = C.bar.showTPS},
        }
        local offset = 2
        local leftmostShown = nil
        for _, element in ipairs(textElements) do
            if element.shown then
                element.fontString:SetPoint("RIGHT", bar, -offset, 0)
                element.fontString:Show()
                offset = offset + C.font.size * 3.5
                leftmostShown = element.fontString
            else
                element.fontString:Hide()
            end
        end

        -- name fills the remaining space
        if leftmostShown then
            bar.name:SetPoint("RIGHT", leftmostShown, "LEFT", -10, 0)
        else
            bar.name:SetPoint("RIGHT", bar, "RIGHT", -10, 0)
        end
    end
    self:UpdateThreatBars()
end

-----------------------------
-- TEST MODE
-----------------------------
-- test mode: the player climbs 2% per tick and takes aggro, then the old tank catches up at 3% per tick
local TEST_TICK_SECONDS     = 1
local TEST_PLAYER_STEP      = 0.02
local TEST_TANK_STEP        = 0.03
local testTicker            = nil
local testPlayer, testTank  = nil, nil

-- test mode units in threat list order. the player is the real player unit, all others are mocked
local TEST_UNITS = {
    { unit = "mage",      class = "MAGE",    threatValue = 11000, outOfMeleeRange = true },
    { unit = "warrior",   class = "WARRIOR", threatValue = 10000, isTanking = true, isMarkedTank = true },
    { unit = "paladin",   class = "PALADIN", threatValue = 9000,  isMarkedTank = true }, -- off tank
    { unit = "hunter",    class = "HUNTER",  threatValue = 8000,  outOfMeleeRange = true },
    { unit = "rogue",     class = "ROGUE",   threatValue = 7000 },
    { unit = "player",    isPlayer = true,   threatValue = 6600 }, -- 60% of the threat needed to pull aggro
    { unit = "hunterpet", threatValue = 6300 }, -- pets have no class
    { unit = "warlock",   class = "WARLOCK", threatValue = 6000,  outOfMeleeRange = true },
    { unit = "priest",    class = "PRIEST",  threatValue = 5000 },
    { unit = "druid",     class = "DRUID",   threatValue = 4000 },
}

-- mocked units by unit token
local testUnits = {}
for i = 1, #TEST_UNITS do
    if not TEST_UNITS[i].isPlayer then
        testUnits[TEST_UNITS[i].unit] = TEST_UNITS[i]
    end
end

-- test mode mocks the unit api for the test units, all other units use the real api
local realUnitApi = nil

local function MockUnitApi()
    if realUnitApi then return end
    local real = {
        UnitExists              = UnitExists,
        UnitName                = UnitName,
        UnitClass               = UnitClass,
        UnitIsPlayer            = UnitIsPlayer,
        UnitIsUnit              = UnitIsUnit,
        UnitReaction            = UnitReaction,
        GetPartyAssignment      = GetPartyAssignment,
        UnitGroupRolesAssigned  = UnitGroupRolesAssigned,
    }
    realUnitApi = real

    UnitExists = function(unit)
        return testUnits[unit] ~= nil or real.UnitExists(unit)
    end
    UnitName = function(unit)
        local testUnit = testUnits[unit]
        if testUnit then return testUnit.class and LOCALIZED_CLASS_NAMES_MALE[testUnit.class] or PET end
        return real.UnitName(unit)
    end
    UnitClass = function(unit)
        local testUnit = testUnits[unit]
        if testUnit then return testUnit.class and LOCALIZED_CLASS_NAMES_MALE[testUnit.class], testUnit.class end
        return real.UnitClass(unit)
    end
    UnitIsPlayer = function(unit)
        if testUnits[unit] then return testUnits[unit].class ~= nil end
        return real.UnitIsPlayer(unit)
    end
    UnitIsUnit = function(a, b)
        if testUnits[a] or testUnits[b] then return a == b end
        return real.UnitIsUnit(a, b)
    end
    UnitReaction = function(unit, other)
        if testUnits[unit] then return 5 end -- friendly
        return real.UnitReaction(unit, other)
    end
    GetPartyAssignment = function(assignment, unit, ...)
        if testUnits[unit] then return assignment == "MAINTANK" and testUnits[unit].isMarkedTank or false end
        return real.GetPartyAssignment and real.GetPartyAssignment(assignment, unit, ...)
    end
    UnitGroupRolesAssigned = function(unit)
        if testUnits[unit] then return testUnits[unit].isMarkedTank and "TANK" or "NONE" end
        return real.UnitGroupRolesAssigned and real.UnitGroupRolesAssigned(unit)
    end
end

local function RestoreUnitApi()
    if not realUnitApi then return end
    UnitExists              = realUnitApi.UnitExists
    UnitName                = realUnitApi.UnitName
    UnitClass               = realUnitApi.UnitClass
    UnitIsPlayer            = realUnitApi.UnitIsPlayer
    UnitIsUnit              = realUnitApi.UnitIsUnit
    UnitReaction            = realUnitApi.UnitReaction
    GetPartyAssignment      = realUnitApi.GetPartyAssignment
    UnitGroupRolesAssigned  = realUnitApi.UnitGroupRolesAssigned
    realUnitApi = nil
end

-- emulates the threat api: percentages are relative to the unit with aggro
local function UpdateTestPercentages()
    local tank = testPlayer.isTanking and testPlayer or testTank
    currentThreatOfLastTank, currentTank = 0, tank
    for _, data in pairs(TC2.threatData) do
        if data.unit == lastTank then currentThreatOfLastTank = data.threatValue end
        if data.isTanking then
            data.rawThreatPercent = 100
            data.scaledPercent = 100
        else
            data.rawThreatPercent = data.threatValue / tank.threatValue * 100
            data.scaledPercent = data.rawThreatPercent / (data.outOfMeleeRange and 1.3 or 1.1)
        end
        data.threatPercent = C.general.rawPercent and data.rawThreatPercent or data.scaledPercent
    end
end

local function ResetTestData()
    wipe(TC2.threatData)
    for i = 1, #TEST_UNITS do
        local testUnit = TEST_UNITS[i]
        TC2.threatData[i] = {
            unit            = testUnit.unit,
            isPlayer        = testUnit.isPlayer,
            isTanking       = testUnit.isTanking,
            outOfMeleeRange = testUnit.outOfMeleeRange,
            threatValue     = testUnit.threatValue,
            tps             = testUnit.threatValue / 15,
        }
        if testUnit.isTanking then testTank = TC2.threatData[i] end
        if testUnit.isPlayer then testPlayer = TC2.threatData[i] end
    end
    -- same rates as TestTick. the tank only gains threat after losing aggro
    testPlayer.tps = testTank.threatValue * 1.1 * TEST_PLAYER_STEP / TEST_TICK_SECONDS
    testTank.tps = 0
    UpdateTestPercentages()
end

local function TestTick()
    local tank = testPlayer.isTanking and testPlayer or testTank
    local chaser = testPlayer.isTanking and testTank or testPlayer
    -- steps are relative to the threat needed to pull aggro from the current tank
    local pullThreat = tank.threatValue * 1.1
    testPlayer.tps = pullThreat * TEST_PLAYER_STEP / TEST_TICK_SECONDS
    testPlayer.threatValue = testPlayer.threatValue + testPlayer.tps * TEST_TICK_SECONDS
    if testPlayer.isTanking then
        testTank.tps = pullThreat * TEST_TANK_STEP / TEST_TICK_SECONDS
        testTank.threatValue = testTank.threatValue + testTank.tps * TEST_TICK_SECONDS
    end
    UpdateTestPercentages()

    if chaser.scaledPercent >= 100 then
        if chaser == testTank then
            -- the tank took aggro back, start over
            ResetTestData()
        else
            tank.isTanking = false
            chaser.isTanking = true
            UpdateTestPercentages()
        end
    end

    TC2:UpdateThreatBars()
    TC2:CheckDamageWarning()
    TC2:CheckTankWarning()
end

function TC2:TestMode()
    if UnitAffectingCombat("player") then return end

    C.frame.test = true
    lastPlayerThreat, lastTankThreat, lastTank = nil, nil, nil
    lastWarnPercent = 100
    lastTankWarnPercent = 100
    MockUnitApi()
    ResetTestData()
    self:UpdateThreatBars()

    if not testTicker then
        testTicker = C_Timer.NewTicker(TEST_TICK_SECONDS, TestTick)
    end
end

function TC2:StopTestMode()
    if not C.frame.test then return end
    C.frame.test = false
    if testTicker then
        testTicker:Cancel()
        testTicker = nil
    end
    RestoreUnitApi()
    wipe(TC2.threatData)
end

-----------------------------
-- VERSION CHECK
-----------------------------

function TC2:OnCommReceived(prefix, message, distribution, sender)
    if prefix == "TC2" then
        -- v? to strip out v from temporarily broken versioning scheme
        local cmd, value = strmatch(message, "^(.*)::v?(.*)$")
        if cmd == "VERSION" then
            if self.version < value and not announcedOutdated then
                announcedOutdated = true
                C_Timer.After(2, function() print(L.message_outdated) end)
            end
        elseif cmd == "INCOMPATIBLE" then
            if self.version < value and not announcedIncompatible then
                announcedIncompatible = true
                C_Timer.After(3, function() print(L.message_incompatible) end)
            end
        end
    end
end

function TC2:PublishVersion()
    if IsInGuild() then
        self:SendCommMessage(self.commPrefix, "VERSION::"..self.version, "GUILD")
    end
end

-- migrate backwards incompatible settings db changes
local function MigrateSettings(db)
    local filter = db.profile.filter
    local frame = db.profile.frame

    -- Convert legacy frame-relative offsets once, preserving the current anchor.
    if not frame.positionInScreenUnits then
        local scale = UIParent:GetEffectiveScale() * frame.scale
        frame.position[4] = frame.position[4] * scale
        frame.position[5] = frame.position[5] * scale
        frame.positionInScreenUnits = true
    end

    -- migrate old outOfMeele format
    if type(filter.outOfMelee) ~= "table" then
        
       -- Reset to the new table structure default values
        filter.outOfMelee = {
            hide                    = false,
            color                   = false,
            overwriteColorEnabled   = false,
            overwriteColor          = {0.2, 0.2, 0.2, 1},
            desaturate              = 0.8,
            darken                  = 0.0,
            fade                    = 0.2,
        }
    
    end
end

-----------------------------
-- EVENTS
-----------------------------
TC2.frame = CreateFrame("Frame", TC2.addonName.."BarFrame", UIParent)

TC2.frame:RegisterEvent("PLAYER_LOGIN")
TC2.frame:SetScript("OnEvent", function(self, event, ...)
    return TC2[event] and TC2[event](TC2, event, ...)
end)
TC2.frame:SetScript("OnUpdate", function(self, elapsed)
    local now = GetTime()
    if now > lastCheckStatusTime + C.general.updateFreq then
        local inCombat = UnitAffectingCombat("player")
        -- always check status in interval if the playerTarget is set to targettarget (i.e. direct traget is friendly)
        -- because THREAT_LIST_UPDATE does not trigger for targettarget. Also the threat api only works in combat
        if callCheckStatus or (TC2.playerTarget == "targettarget" and inCombat) then
            CheckStatus() -- also checks warnings
        -- threat updates only fire when threat changes, so repeating warnings are checked here
        elseif inCombat then
            TC2:CheckDamageWarning(true)
            TC2:CheckTankWarning(true)
        end
    end
end)

function TC2:PLAYER_ENTERING_WORLD(...)
    -- loading screens, relogs and reloads can swallow ENCOUNTER_END
    currentEncounterName = nil
    self.playerName = UnitName("player")
    self.numGroupMembers = IsInRaid() and GetNumGroupMembers() or GetNumSubgroupMembers()

    if isForever and self.playerClass == "PALADIN" then
        UpdateRighteousFury()
    end
    CheckStatus()
end

function TC2:UI_SCALE_CHANGED()
    if not self.sizing then
        ApplyPosition(self.frame)
    end
end

function TC2:GLOBAL_MOUSE_UP(event, button)
    if button == "LeftButton" then
        FinishResize(self.frame)
    end
end

function TC2:PLAYER_TARGET_CHANGED(...)
    threatHistory.current = nil
    UpdatePlayerTarget()

    TC2:StopTestMode()
    CheckStatus()
end

-- Only registered on clients with target-of-target mode; Retail and Forever do not use this alias.
TC2.UNIT_TARGET = TC2.PLAYER_TARGET_CHANGED

function TC2:GROUP_ROSTER_UPDATE(...)
    self.numGroupMembers = IsInRaid() and GetNumGroupMembers() or GetNumSubgroupMembers()

    CheckStatusDeferred()
end

function TC2:ZONE_CHANGED_NEW_AREA(...)
    CheckStatus()
end

function TC2:PLAYER_REGEN_DISABLED(...)
    UpdatePlayerTarget() -- for friendly mobs that turn hostile like vaelastrasz
    TC2:StopTestMode()
    CheckStatus()
end

function TC2:PLAYER_REGEN_ENABLED(...)
    -- collectgarbage()
    TC2:StopTestMode()
    if isForever and TC2.playerClass == "PALADIN" then
        UpdateRighteousFury()
    end
    CheckStatus()
end

function TC2:UNIT_AURA(...)
    UpdateRighteousFury()
end

function TC2:ENCOUNTER_START(event, encounterID, encounterName)
    currentEncounterName = encounterName
    CheckStatusDeferred()
end

function TC2:ENCOUNTER_END(...)
    currentEncounterName = nil
    CheckStatusDeferred()
end

function TC2:UNIT_THREAT_LIST_UPDATE(event, unitTarget)
    TC2:StopTestMode()
    if TC2.playerTarget == unitTarget then
        CheckStatusDeferred()
    end
end

function TC2:PLAYER_LOGIN()
    self.playerClass = select(2, _G.UnitClass("player"))

    -- creates by default character specific profile, when 3rd argument is obmitted
    self.db = LibStub("AceDB-3.0"):New("ThreatClassic2DB", self.defaultConfig, true)
    -- per spec profiles. may switch the profile right away, so this runs before migrating settings
    LibStub("LibDualSpec-1.0"):EnhanceDatabase(self.db, self.addonName)

    -- migrate settings to new structure for backwards incompatible changes
    MigrateSettings(self.db)

    C = self.db.profile

    self.db.RegisterCallback(self, "OnProfileChanged", "RefreshProfile")
    self.db.RegisterCallback(self, "OnProfileCopied", "RefreshProfile")
    self.db.RegisterCallback(self, "OnProfileReset", "RefreshProfile")

    self:SetBarCount()
    self:SetupUnits()
    self:SetupFrame()

    -- Get Colors
    TC2.colorFallback = {0.8, 0, 0.8, C.bar.alpha}

    -- Test Mode
    C.frame.test = false

    if C.general.welcome then
        print("|c00FFAA00"..self.addonName.." v"..self.version.." - "..L.message_welcome.."|r")
    end
    self:RegisterComm(self.commPrefix)
    self:PublishVersion()

    self.frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    self.frame:RegisterEvent("UI_SCALE_CHANGED")
    self.frame:RegisterEvent("GROUP_ROSTER_UPDATE")
    self.frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    self.frame:RegisterEvent("PLAYER_TARGET_CHANGED")
    -- Retail and Forever disable target-of-target mode, so the mob changing
    -- victims must not trigger this handler and reset current TPS history.
    if not (isMainline or isForever) then
        self.frame:RegisterUnitEvent("UNIT_TARGET", "target")
    end

    if isForever and self.playerClass == "PALADIN" then
        self.frame:RegisterUnitEvent("UNIT_AURA", "player")
    end
    self.frame:RegisterEvent("PLAYER_REGEN_DISABLED")
    self.frame:RegisterEvent("PLAYER_REGEN_ENABLED")

    self.frame:RegisterEvent("UNIT_THREAT_LIST_UPDATE")

    if isMainline or isForever then
        self.frame:RegisterEvent("ENCOUNTER_START")
        self.frame:RegisterEvent("ENCOUNTER_END")
    end

    -- Setup Config
    self:SetupConfig()

    self.frame:UnregisterEvent("PLAYER_LOGIN")
    self.PLAYER_LOGIN = nil
end

-----------------------------
-- SETUP
-----------------------------
function TC2:SetupUnits()
    self.partyUnits = {}
    self.partyPetUnits = {}
    self.raidUnits = {}
    self.raidPetUnits = {}
    for i = 1, 4 do
        self.partyUnits[i] = format("party%d", i)
        self.partyPetUnits[i] = format("partypet%d", i)
    end
    for i = 1, 40 do
        self.raidUnits[i] = format("raid%d", i)
        self.raidPetUnits[i] = format("raidpet%d", i)
    end
end

function TC2:SetupFrame()
    self.frame:SetFrameLevel(1)
    self.frame:SetScript("OnHide", FinishResize)

    self.frame.bg = self.frame:CreateTexture(nil, "BACKGROUND", nil, -8)
    self.frame.bg:SetColorTexture(1, 1, 1, 1)

    self.frame.resize = CreateFrame("Frame", self.addonName.."Resize", self.frame)
    self.frame.resize:SetPoint("BOTTOMRIGHT", self.frame, "BOTTOMRIGHT", 0, 0)
    self.frame.resize:SetSize(12, 12)
    self.frame.resizeTexture = self.frame.resize:CreateTexture()
    self.frame.resizeTexture:SetTexture([[Interface\ChatFrame\UI-ChatIM-SizeGrabber-Up]])
    self.frame.resizeTexture:SetDesaturated(true)
    self.frame.resizeTexture:SetPoint("TOPLEFT", self.frame.resize)
    self.frame.resizeTexture:SetPoint("BOTTOMRIGHT", self.frame.resize, "BOTTOMRIGHT", 0, 0)

    -- Setup Header
    self.frame.header = CreateStatusBar(self.frame, true)
    self.frame.header:SetScript("OnMouseUp", function(self, button)
        if button == "RightButton" then
            MenuUtil.CreateContextMenu(TC2.frame.header, TC2.MenuGenerator)
        end
    end)
    self.frame.header:EnableMouse(true)

    self.frame.header.text = CreateFS(self.frame.header)
    self.frame.header.text:SetPoint("LEFT", self.frame.header, 4, -1)
    self.frame.header.text:SetPoint("RIGHT", self.frame.header, -4, -1)
    self.frame.header.text:SetJustifyH("LEFT")
    self.frame.header.text:SetWordWrap(false)

    self:UpdateFrame()
end

function TC2.MenuGenerator(owner, rootDescription)
    rootDescription:CreateCheckbox(L.frame_lock, function() return C.frame.locked end, 
        function()
            C.frame.locked = not C.frame.locked
            TC2:UpdateFrame()
        end
    )
    rootDescription:CreateCheckbox(L.frame_test, function() return C.frame.test end, 
        function()
            if C.frame.test then
                TC2:StopTestMode()
                CheckStatus()
            else
                TC2:TestMode()
            end
        end
    )
    rootDescription:CreateButton(L.gui_config, 
        function()
            LibStub("AceConfigDialog-3.0"):Open("ThreatClassic2")
        end
    )
end

-----------------------------
-- CONFIG
-----------------------------
function TC2:SetupConfig()
    self.configTable.args.profiles = LibStub("AceDBOptions-3.0"):GetOptionsTable(self.db)
    LibStub("LibDualSpec-1.0"):EnhanceOptions(self.configTable.args.profiles, self.db)
    LibStub("AceConfigRegistry-3.0"):RegisterOptionsTable(TC2.addonName, self.configTable)

    local ACD = LibStub("AceConfigDialog-3.0")
    self.config = {}
    self.configIds = {}

    self.config.general, self.configIds.general        = ACD:AddToBlizOptions(TC2.addonName, TC2.addonName, nil, "general")
    self.config.appearance, self.configIds.appearance  = ACD:AddToBlizOptions(TC2.addonName, L.appearance, TC2.addonName, "appearance")
    self.config.filter, self.configIds.filter          = ACD:AddToBlizOptions(TC2.addonName, L.filter, TC2.addonName, "filter")
    self.config.warnings, self.configIds.warnings      = ACD:AddToBlizOptions(TC2.addonName, L.warnings, TC2.addonName, "warnings")
    self.config.profiles, self.configIds.profiles      = ACD:AddToBlizOptions(TC2.addonName, L.profiles, TC2.addonName, "profiles")
end

function TC2:RefreshProfile()
    -- profiles switched to (manually or by spec) may not be migrated yet
    MigrateSettings(self.db)
    C = self.db.profile
    CheckVisibility()
    TC2:UpdateFrame()
end

-- how tanking is detected differs between retail, forever and classic
local tankingDesc = (isForever and L.warnings_disableWhileTanking_desc_forever)
    or (isMainline and L.warnings_disableWhileTanking_desc_mainline)
    or L.warnings_disableWhileTanking_desc

TC2.configTable = {
    type = "group",
    name = TC2.addonName,
    get = function(info)
        return C[info[1]][info[2]]
    end,
    set = function(info, value) C[info[1]][info[2]] = value end,
    args = {
        general = {
            order = 1,
            type = "group",
            name = L.general,
            args = {
                general = {
                    order = 1,
                    name = L.general,
                    type = "header",
                },
                test = {
                    order = 1.5,
                    name = L.frame_test,
                    desc = L.frame_test_desc,
                    type = "execute",
                    func = function(info, value)
                        if C.frame.test then
                            TC2:StopTestMode()
                            CheckStatus()
                        else
                            TC2:TestMode()
                        end
                    end,
                },
                welcome = {
                    order = 2,
                    name = L.general_welcome,
                    type = "toggle",
                    width = "full",
                },
                rawPercent = {
                    order = 3,
                    name = L.general_rawPercent,
                    type = "toggle",
                    width = "full",
                    set = function(info, value)
                        C[info[1]][info[2]] = value
                        if C.frame.test then
                            TC2:TestMode()
                        end
                    end,
                },
                downscaleThreat = {
                    order = 4,
                    name = L.general_downscaleThreat,
                    desc = L.general_downscaleThreatDesc,
                    type = "toggle",
                    width = "full",
                    hidden = isMainline or isForever,
                },
                updateFreq = {
                    order = 5,
                    name = L.general_updateFreq,
                    desc = L.general_updateFreq_desc,
                    type = "range",
                    width = "double",
                    min = 0.05,
                    max = 1,
                    step = 0.01,
                    bigStep = 0.05,
                },
                --[[
                minimap = {
                    order = 3,
                    name = L.general_test,
                    type = "toggle",
                    width = "full",
                },
                --]]
                --[[
                ignorePets = {
                    order = 4,
                    name = L.general_ignorePets,
                    type = "toggle",
                    width = "full",
                },
                --]]
                visibility = {
                    order = 5.5,
                    name = L.visibility,
                    type = "header",
                },
                hideOOC = {
                    order = 6,
                    name = L.visibility_hideOOC,
                    type = "toggle",
                    width = "full",
                    set = function(info, value)
                        C[info[1]][info[2]] = value
                        CheckStatus()
                    end,
                },
                hideSolo = {
                    order = 7,
                    name = L.visibility_hideSolo,
                    type = "toggle",
                    width = "full",
                    set = function(info, value)
                        C[info[1]][info[2]] = value
                        CheckStatus()
                    end,
                },
                hideInPVP = {
                    order = 8,
                    name = L.visibility_hideInPvP,
                    type = "toggle",
                    width = "full",
                    set = function(info, value)
                        C[info[1]][info[2]] = value
                        CheckStatus()
                    end,
                },
                hideOpenWorld = {
                    order = 9,
                    name = L.visibility_hideOpenWorld,
                    type = "toggle",
                    width = "full",
                    set = function(info, value)
                        C[info[1]][info[2]] = value
                        CheckStatus()
                    end,
                },
                hideAlways = {
                    order = 10,
                    name = L.visibility_hideAlways,
                    type = "toggle",
                    width = "full",
                    set = function(info, value)
                        C[info[1]][info[2]] = value
                        CheckStatus()
                    end,
                },
            },
        },
        appearance = {
            order = 2,
            type = "group",
            name = L.appearance,
            get = function(info)
                return C[info[2]][info[3]]
            end,
            set = function(info, value)
                C[info[2]][info[3]] = value
                TC2:UpdateFrame()
            end,
            args = {
                frame = {
                    order = 1,
                    name = L.frame,
                    type = "group",
                    inline = true,
                    args = {
                        locked = {
                            order = 2,
                            name = L.frame_lock,
                            type = "toggle",
                        },
                        strata = {
                            order = 3,
                            name = L.frame_strata,
                            type = "select",
                            values = {
                                ["1-BACKGROUND"] = "BACKGROUND",
                                ["2-LOW"] = "LOW",
                                ["3-MEDIUM"] = "MEDIUM",
                                ["4-HIGH"] = "HIGH",
                                ["5-DIALOG"] = "DIALOG",
                                ["6-FULLSCREEN"] = "FULLSCREEN",
                                ["7-FULLSCREEN_DIALOG"] = "FULLSCREEN_DIALOG",
                                ["8-TOOLTIP"] = "TOOLTIP",
                            },
                            style = "dropdown",
                        },
                        -- width here
                        headerShow = {
                            order = 4,
                            name = L.frame_headerShow,
                            type = "toggle",
                        },
                        framePosition = {
                            order = 5,
                            name = L.frame_position,
                            type = "group",
                            inline = true,
                            args = {
                                width = {
                                    order = 3,
                                    name = L.frame_width,
                                    type = "range",
                                    min = 64,
                                    max = screenWidth,
                                    step = 0.01,
                                    bigStep = 1,
                                    get = function(info)
                                        return C[info[2]][info[4]]
                                    end,
                                    set = function(info, value)
                                        C[info[2]][info[4]] = value
                                        TC2:SetBarCount()
                                        TC2:UpdateFrame()
                                    end,
                                },
                                height = {
                                    order = 4,
                                    name = L.frame_height,
                                    type = "range",
                                    min = 10,
                                    max = screenHeight,
                                    step = 0.01,
                                    bigStep = 1,
                                    get = function(info)
                                        return C[info[2]][info[4]]
                                    end,
                                    set = function(info, value)
                                        C[info[2]][info[4]] = value
                                        TC2:SetBarCount()
                                        TC2:UpdateFrame()
                                    end,
                                },
                                xOffset = {
                                    order = 5,
                                    name = L.frame_xOffset,
                                    type = "range",
                                    softMin = 0,
                                    softMax = screenWidth,
                                    step = 0.01,
                                    bigStep = 1,
                                    get = function(info)
                                        return C[info[2]].position[4]
                                    end,
                                    set = function(info, value)
                                        C[info[2]].position[4] = value
                                        TC2:UpdateFrame()
                                    end,
                                },
                                yOffset = {
                                    order = 5,
                                    name = L.frame_yOffset,
                                    type = "range",
                                    softMin = -screenHeight,
                                    softMax = 0,
                                    step = 0.01,
                                    bigStep = 1,
                                    get = function(info)
                                        return C[info[2]].position[5]
                                    end,
                                    set = function(info, value)
                                        C[info[2]].position[5] = value
                                        TC2:UpdateFrame()
                                    end,
                                },
                            },
                        },
                        scale = {
                            order = 5,
                            name = L.frame_scale,
                            type = "range",
                            min = 50,
                            max = 300,
                            step = 1,
                            bigStep = 10,
                            get = function(info)
                                return C[info[2]][info[3]] * 100
                            end,
                            set = function(info, value)
                                C[info[2]][info[3]] = value / 100
                                TC2:UpdateFrame()
                            end,
                        },
                        growUp = {
                            order = 6,
                            name = L.frame_growup,
                            type = "toggle",
                        },
                        frameColors = {
                            order = 7,
                            name = L.color,
                            type = "group",
                            inline = true,
                            get = function(info)
                                return unpack(C[info[2]][info[4]])
                            end,
                            set = function(info, r, g, b, a)
                                local cfg = C[info[2]][info[4]]
                                cfg[1] = r
                                cfg[2] = g
                                cfg[3] = b
                                cfg[4] = a
                                TC2:UpdateFrame()
                            end,

                            args = {
                                color = {
                                    order = 1,
                                    name = L.frame_bg,
                                    type = "color",
                                    hasAlpha = true,
                                },
                                headerColor = {
                                    order = 2,
                                    name = L.frame_header,
                                    type = "color",
                                    hasAlpha = true,
                                },
                            },
                        },
                    },
                },
                bar = {
                    order = 2,
                    name = L.bar,
                    type = "group",
                    inline = true,
                    args = {
                        height = {
                            order = 3,
                            name = L.bar_height,
                            type = "range",
                            min = 6,
                            max = 64,
                            step = 1,
                        },
                        padding = {
                            order = 4,
                            name = L.bar_padding,
                            type = "range",
                            min = 0,
                            max = 16,
                            step = 1,
                        },
                        alpha = {
                            order = 5,
                            name = L.bar_alpha,
                            type = "range",
                            min = 0,
                            max = 1,
                            step = 0.01,
                        },
                        texture = {
                            order = 6,
                            name = L.bar_texture,
                            type = "select",
                            dialogControl = 'LSM30_Statusbar',
                            values = AceGUIWidgetLSMlists.statusbar,
                        },
                        border = {
                            order = 7,
                            name = L.backdrop_edge,
                            type = "header",
                        },
                        edgeColor = {
                            order = 8,
                            name = L.backdrop_edgeColor,
                            type = "color",
                            hasAlpha = true,
                            get = function(info)
                                return unpack(C.backdrop.edgeColor)
                            end,
                            set = function(info, r, g, b, a)
                                local cfg = C.backdrop.edgeColor
                                cfg[1] = r
                                cfg[2] = g
                                cfg[3] = b
                                cfg[4] = a
                                TC2:UpdateFrame()
                            end,
                        },
                        edgeTexture = {
                            order = 9,
                            name = L.backdrop_edgeTexture,
                            type = "select",
                            dialogControl = 'LSM30_Border',
                            values = AceGUIWidgetLSMlists.border,
                            get = function(info)
                                return C.backdrop.edgeTexture
                            end,
                            set = function(info, value)
                                C.backdrop.edgeTexture = value
                                TC2:UpdateFrame()
                            end,
                        },
                        edgeSize = {
                            order = 10,
                            name = L.backdrop_edgeSize,
                            type = "range",
                            min = 1,
                            max = 16,
                            step = 1,
                            get = function(info)
                                return C.backdrop.edgeSize
                            end,
                            set = function(info, value)
                                C.backdrop.edgeSize = value
                                TC2:UpdateFrame()
                            end,
                        },
                        backdrop = {
                            order = 11,
                            name = L.backdrop,
                            type = "header",
                        },
                        backdropColor = {
                            order = 12,
                            name = L.backdrop_color,
                            type = "color",
                            hasAlpha = true,
                            get = function(info)
                                return unpack(C.backdrop.color)
                            end,
                            set = function(info, r, g, b, a)
                                local cfg = C.backdrop.color
                                cfg[1] = r
                                cfg[2] = g
                                cfg[3] = b
                                cfg[4] = a
                                TC2:UpdateFrame()
                            end,
                        },
                        backdropTexture = {
                            order = 13,
                            name = L.backdrop_texture,
                            type = "select",
                            dialogControl = 'LSM30_Statusbar',
                            values = AceGUIWidgetLSMlists.statusbar,
                            get = function(info)
                                return C.backdrop.texture
                            end,
                            set = function(info, value)
                                C.backdrop.texture = value
                                TC2:UpdateFrame()
                            end,
                        },
                        textOptions = {
                            order = 14,
                            name = L.bar_textOptions,
                            type = "header",
                        },
                        showThreatValue = {
                            order = 15,
                            name = L.bar_showThreatValue,
                            type = "toggle",
                        },
                        showThreatPercentage = {
                            order = 16,
                            name = L.bar_showThreatPercentage,
                            type = "toggle",
                        },
                        showTPS = {
                            order = 16.5,
                            name = L.bar_showTPS,
                            desc = L.bar_showTPS_desc,
                            type = "toggle",
                        },
                        extraOptions = {
                            order = 17,
                            name = L.bar_extraOptions,
                            type = "header",
                        },
                        showPullAggroBar = {
                            order = 18,
                            name = L.bar_showPullAggroBar,
                            type = "toggle",
                        },
                        showIgniteIndicator = {
                            order = 19,
                            name = L.bar_showIgniteIndicator,
                            desc = L.bar_showIgniteIndicator_desc,
                            type = "toggle",
                            -- Hide this if we are NOT on Vanilla Classic
                            hidden = WOW_PROJECT_ID ~= WOW_PROJECT_CLASSIC,
                        },
                        pullAggroBarOptions = {
                            order = 20,
                            name = L.bar_pullAggroBarOptions,
                            type = "header",
                            hidden = function() return not C.bar.showPullAggroBar end,
                        },
                        pullAggroBarColor = {
                            order = 21,
                            name = L.bar_pullAggroBarColor,
                            type = "color",
                            hasAlpha = true,
                            hidden = function() return not C.bar.showPullAggroBar end,
                            get = function(info)
                                return unpack(C.bar.pullAggroBarColor)
                            end,
                            set = function(info, r, g, b, a)
                                local cfg = C.bar.pullAggroBarColor
                                cfg[1] = r
                                cfg[2] = g
                                cfg[3] = b
                                cfg[4] = a
                                TC2:UpdateFrame()
                            end,
                        },
                        pullAggroBarText = {
                            order = 22,
                            name = L.bar_pullAggroBarText,
                            type = "input",
                            multiline = false,
                            hidden = function() return not C.bar.showPullAggroBar end,
                        },
                        pullAggroBarGrow = {
                            order = 23,
                            name = L.bar_pullAggroBarGrow,
                            desc = L.bar_pullAggroBarGrow_desc,
                            type = "toggle",
                            hidden = function() return not C.bar.showPullAggroBar end,
                        },
                        pullAggroBarPercentage = {
                            order = 24,
                            name = L.bar_pullAggroBarPercentage,
                            desc = L.bar_pullAggroBarPercentage_desc,
                            type = "select",
                            values = {
                                ["RELATIVE"] = L.bar_pullAggroBarPercentage_relative,
                                ["ABSOLUTE"] = L.bar_pullAggroBarPercentage_absolute,
                            },
                            style = "dropdown",
                            hidden = function() return not C.bar.showPullAggroBar end,
                        },
                        pullAggroBarTimeToAggro = {
                            order = 25,
                            name = L.bar_pullAggroBarTimeToAggro,
                            desc = L.bar_pullAggroBarTimeToAggro_desc,
                            type = "toggle",
                            hidden = function() return not C.bar.showPullAggroBar end,
                            disabled = function() return not C.bar.showTPS end,
                        },
                        
                    },
                },
                igniteIndicator = {
                    order = 4,
                    name = L.igniteIndicator,
                    type = "group",
                    inline = true,
                    hidden = function() return WOW_PROJECT_ID ~= WOW_PROJECT_CLASSIC or not C.bar.showIgniteIndicator end,
                    args = {
                        size = {
                            order = 1,
                            name = L.igniteIndicator_size,
                            type = "range",
                            min = 6,
                            max = 64,
                            step = 0.1,
                        },
                        makeRound = {
                            order = 2,
                            name = L.igniteIndicator_makeRound,
                            desc = L.igniteIndicator_makeRound_desc,
                            type = "toggle",
                        }
                    }
                },
                customBarColors = {
                    order = 5,
                    name = L.customBarColors,
                    type = "group",
                    inline = true,
                    args = {
                        playerEnabled = {
                            order = 1,
                            name = L.customBarColorsPlayer_enabled,
                            desc = L.customBarColorsPlayer_desc,
                            type = "toggle",
                            width = 1.3,
                        },
                        activeTankEnabled = {
                            order = 2,
                            name = L.customBarColorsActiveTank_enabled,
                            type = "toggle",
                            width = "double",
                        },
                        otherUnitEnabled = {
                            order = 3,
                            name = L.customBarColorsOtherUnit_enabled,
                            type = "toggle",
                            width = 1.3,
                        },
                        offTankEnabled = {
                            order = 4,
                            name = L.customBarColorsOffTank_enabled,
                            desc = L.customBarColorsOffTank_desc,
                            type = "toggle",
                            width = "double",
                        },
                        igniteEnabled = {
                            order = 5,
                            name = L.customBarColorsIgnite_enabled,
                            desc = L.customBarColorsIgnite_desc,
                            type = "toggle",
                            -- Hide this if we are NOT on Vanilla Classic
                            hidden = WOW_PROJECT_ID ~= WOW_PROJECT_CLASSIC,
                        },
                        colors = {
                            order = 6,
                            name = L.color,
                            type = "group",
                            inline = false,
                            get = function(info)
                                return unpack(C[info[2]][info[4]])
                            end,
                            set = function(info, r, g, b, a)
                                local cfg = C[info[2]][info[4]]
                                cfg[1] = r
                                cfg[2] = g
                                cfg[3] = b
                                cfg[4] = a
                                TC2:UpdateFrame()
                            end,
                            args = {
                                playerColor = {
                                    order = 1,
                                    name = L.customBarColorsPlayer_color,
                                    type = "color",
                                    hasAlpha = true,
                                },
                                activeTankColor = {
                                    order = 2,
                                    name = L.customBarColorsActiveTank_color,
                                    type = "color",
                                    hasAlpha = true,
                                    width="double",
                                },
                                otherUnitColor = {
                                    order = 3,
                                    name = L.customBarColorsOtherUnit_color,
                                    type = "color",
                                    hasAlpha = true,
                                },
                                offTankColor = {
                                    order = 4,
                                    name = L.customBarColorsOffTank_color,
                                    type = "color",
                                    hasAlpha = true,
                                    width="double",
                                },
                                igniteColor = {
                                    order = 5,
                                    name = L.customBarColorsIgnite_color,
                                    type = "color",
                                    hasAlpha = true,
                                    -- Hide this if we are NOT on Vanilla Classic
                                    hidden = WOW_PROJECT_ID ~= WOW_PROJECT_CLASSIC,
                                },
                            },
                        },
                    },
                },
                font = {
                    order = 5,
                    name = L.font,
                    type = "group",
                    inline = true,
                    args = {
                        size = {
                            order = 2,
                            name = L.font_size,
                            type = "range",
                            min = 6,
                            max = 64,
                            step = 1,
                        },
                        style = {
                            order = 3,
                            name = L.font_style,
                            type = "select",
                            values = {
                                [""] = L.NONE,
                                ["OUTLINE"] = L.OUTLINE,
                                ["THICKOUTLINE"] = L.THICKOUTLINE,
                            },
                            style = "dropdown",
                        },
                        name = {
                            order = 4,
                            name = L.font_name,
                            type = "select",
                            dialogControl = 'LSM30_Font',
                            values = AceGUIWidgetLSMlists.font,
                        },
                        shadow = {
                            order = 5,
                            name = L.font_shadow,
                            type = "toggle",
                            width = "full",
                        },
                    },
                },
                reset = {
                    order = 6,
                    name = L.reset,
                    type = "execute",
                    func = function(info, value)
                        TC2.db.profile = TC2.defaultConfig
                        TC2:UpdateFrame()
                    end,
                },
            },
        },
        filter = {
            order = 3,
            type = "group",
            name = L.filter,
            args = {
                outOfMeleeGroup = {
                    type = "group",
                    name = L.filter_outOfMelee,
                    inline = true, -- Draws a nice border box around these options
                    order = 1,
                    args = {
                        description = {
                            type = "description",
                            name = L.filter_outOfMelee_desc,
                            order = 0.5,
                        },
                        hide = {
                            type = "toggle",
                            name = L.filter_hideOutOfMelee,
                            order = 1,
                            width = "normal", -- Keeps it on the left side
                            get = function(info) return C.filter.outOfMelee.hide end,
                            set = function(info, value)
                                C.filter.outOfMelee.hide = value
                                -- either this or desaturate
                                if value then
                                    C.filter.outOfMelee.color = false
                                end
                                TC2:UpdateFrame()
                            end,
                        },
                        color = {
                            type = "toggle",
                            name = L.filter_colorOutOfMelee,
                            order = 2,
                            width = "normal", -- Sits right next to the Hide toggle
                            get = function(info) return C.filter.outOfMelee.color end,
                            set = function(info, value)
                                C.filter.outOfMelee.color = value
                                -- either this or desaturate
                                if value then
                                    C.filter.outOfMelee.hide = false
                                end
                                TC2:UpdateFrame()
                            end,
                        },
                        overwriteColorEnabled = {
                            order = 3,
                            name = L.filter_overwriteColorEnabled,
                            type = "toggle",
                            hidden = function() return not C.filter.outOfMelee.color end,
                            get = function(info) return C.filter.outOfMelee.overwriteColorEnabled end,
                            set = function(info, value)
                                C.filter.outOfMelee.overwriteColorEnabled = value
                                TC2:UpdateFrame()
                            end,
                        },
                        overwriteColor = {
                            order = 4,
                            name = L.filter_overwriteColor,
                            type = "color",
                            hasAlpha = true,
                            hidden = function() return not C.filter.outOfMelee.color end,
                            get = function(info)
                                return unpack(C.filter.outOfMelee.overwriteColor)
                            end,
                            set = function(info, r, g, b, a)
                                local cfg = C.filter.outOfMelee.overwriteColor
                                cfg[1] = r
                                cfg[2] = g
                                cfg[3] = b
                                cfg[4] = a
                                TC2:UpdateFrame()
                            end,
                        },
                        desaturate = {
                            type = "range",
                            name = L.filter_desaturateOutOfMelee,
                            desc = L.filter_desaturateOutOfMelee_desc,
                            order = 5,
                            min = 0,
                            max = 100,
                            step = 1,
                            width = "double",
                            -- Map the 0.0-1.0 backend value to the 0-100 UI slider
                            get = function(info) 
                                return (C.filter.outOfMelee.desaturate or 1.0) * 100 
                            end,
                            -- Convert the 0-100 UI slider back down to a 0.0-1.0 multiplier
                            set = function(info, value)
                                C.filter.outOfMelee.desaturate = value / 100
                                TC2:UpdateFrame()
                            end,
                            hidden = function() return not C.filter.outOfMelee.color end,
                        },
                        darken = {
                            type = "range",
                            name = L.filter_darkenOutOfMelee,
                            desc = L.filter_darkenOutOfMelee_desc,
                            order = 6,
                            min = 0,
                            max = 100,
                            step = 1,
                            width = "double",
                            -- Map the 0.0-1.0 backend value to the 0-100 UI slider
                            get = function(info) 
                                return (C.filter.outOfMelee.darken or 1.0) * 100 
                            end,
                            -- Convert the 0-100 UI slider back down to a 0.0-1.0 multiplier
                            set = function(info, value)
                                C.filter.outOfMelee.darken = value / 100
                                TC2:UpdateFrame()
                            end,
                            hidden = function() return not C.filter.outOfMelee.color end,
                        },
                        fade = {
                            type = "range",
                            name = L.filter_fadeOutOfMelee,
                            desc = L.filter_fadeOutOfMelee_desc,
                            order = 7,
                            min = 0,
                            max = 100,
                            step = 1,
                            width = "double",
                            -- Map the 0.0-1.0 backend value to the 0-100 UI slider
                            get = function(info) 
                                return (C.filter.outOfMelee.fade or 1.0) * 100 
                            end,
                            -- Convert the 0-100 UI slider back down to a 0.0-1.0 multiplier
                            set = function(info, value)
                                C.filter.outOfMelee.fade = value / 100
                                TC2:UpdateFrame()
                            end,
                            hidden = function() return not C.filter.outOfMelee.color end,
                        },
                    },
                },
                yourself = {
                    order = 2,
                    name = L.filter_yourself,
                    type = "toggle",
                    width = "full",
                    get = function(info) return C.filter.yourself end,
                    set = function(info, value)
                        C.filter.yourself = value
                        TC2:UpdateFrame()
                    end,
                },
                useTargetList = {
                    order = 3,
                    name = (isMainline or isForever) and L.filter_useTargetList_mainline or L.filter_useTargetList,
                    type = "toggle",
                    width = "full",
                    get = function(info) return C.filter.useTargetList end,
                    set = function(info, value)
                        C.filter.useTargetList = value
                        TC2:UpdateFrame()
                    end,
                },
                targetList = {
                    order = 4,
                    name = L.filter_targetList,
                    desc = (isMainline or isForever) and L.filter_targetList_desc_mainline or L.filter_targetList_desc,
                    type = "input",
                    width = "full",
                    multiline = 8,
                    get = function(info)
                        -- restore insertion order by adding to an array using integer keys
                        sortedTargets = {}
                        for target, index in pairs(C[info[1]][info[2]]) do
                            sortedTargets[index] = target
                        end
                        -- rebuild string
                        targetString = ""
                        for _ , target in pairs(sortedTargets) do
                            targetString = targetString .. target .. "\n"
                        end
                        return targetString
                    end,
                    set = function(info, value)
                        targets = {}
                        num = 1
                        -- built a target set but preserve insertion order information
                        for target in value:gmatch("[^\n]+") do
                            targets[target] = num
                            num = num + 1
                        end
                        C[info[1]][info[2]] = targets
                        TC2:UpdateFrame()
                    end,
                    disabled = function() return not C.filter.useTargetList end,
                },
            },
        },
        warnings = {
            order = 4,
            type = "group",
            name = L.warnings,
            args = {
                damage = {
                    order = 1,
                    type = "group",
                    name = L.warnings_damageMode,
                    inline = true,
                    get = function(info) return C.warnings[info[#info]] end,
                    set = function(info, value) C.warnings[info[#info]] = value end,
                    args = {
                        description = {
                            order = 0.5,
                            type = "description",
                            name = L.warnings_damageMode_desc,
                        },
                        disableWhileTanking = {
                            order = 1,
                            name = L.warnings_disableWhileTanking,
                            desc = tankingDesc,
                            type = "toggle",
                            width = "full",
                        },
                        threshold = {
                            order = 2,
                            name = L.warnings_threshold,
                            desc = L.warnings_threshold_desc,
                            type = "range",
                            width = "double",
                            min = 5,
                            softMin = 50,
                            max = 100,
                            step = 1,
                            bigStep = 5,
                        },
                        minThreatAmount = {
                            order = 3,
                            name = L.warnings_minThreatAmount,
                            desc = L.warnings_minThreatAmount_desc,
                            type = "range",
                            width = "double",
                            min = 1,
                            softMin = 100,
                            softMax = 10000,
                            step = 1,
                            bigStep = 100,
                        },
                        cooldown = {
                            order = 4,
                            name = L.warnings_cooldown,
                            desc = L.warnings_cooldown_desc,
                            type = "range",
                            width = "double",
                            min = 1,
                            max = 120,
                            softMax = 30,
                            step = 1,
                        },
                        repeatWarning = {
                            order = 5,
                            name = L.warnings_repeatWarning,
                            desc = L.warnings_repeatWarning_desc,
                            type = "toggle",
                            width = "full",
                        },
                        flash = {
                            order = 6,
                            name = L.warnings_flash,
                            type = "toggle",
                            width = "full",
                        },
                        sound = {
                            order = 7,
                            name = L.warnings_sound,
                            type = "toggle",
                            width = "full",
                        },
                        soundFile = {
                            type = "select", dialogControl = 'LSM30_Sound',
                            order = 8,
                            name = L.warnings_soundFile,
                            values = AceGUIWidgetLSMlists.sound,
                            disabled = function() return not C.warnings.sound end,
                        },
                        soundChannel = {
                            type = "select",
                            order = 9,
                            name = L.warnings_soundChannel,
                            values = SoundChannels,
                            disabled = function() return not C.warnings.sound end,
                        },
                    },
                },
                tank = {
                    order = 2,
                    type = "group",
                    name = L.warnings_tankMode,
                    inline = true,
                    get = function(info) return C.warnings[info[#info]] end,
                    set = function(info, value) C.warnings[info[#info]] = value end,
                    args = {
                        description = {
                            order = 0.5,
                            type = "description",
                            name = L.warnings_tankMode_desc,
                        },
                        tankOnlyWhileTanking = {
                            order = 1,
                            name = L.warnings_tankOnlyWhileTanking,
                            desc = tankingDesc,
                            type = "toggle",
                            width = "full",
                        },
                        tankThreshold = {
                            order = 2,
                            name = L.warnings_threshold,
                            desc = L.warnings_tankThreshold_desc,
                            type = "range",
                            width = "double",
                            min = 5,
                            softMin = 50,
                            max = 100,
                            step = 1,
                            bigStep = 5,
                        },
                        tankMinThreatAmount = {
                            order = 3,
                            name = L.warnings_minThreatAmount,
                            desc = L.warnings_minThreatAmount_desc,
                            type = "range",
                            width = "double",
                            min = 1,
                            softMin = 100,
                            softMax = 10000,
                            step = 1,
                            bigStep = 100,
                        },
                        tankCooldown = {
                            order = 4,
                            name = L.warnings_cooldown,
                            desc = L.warnings_cooldown_desc,
                            type = "range",
                            width = "double",
                            min = 1,
                            max = 120,
                            softMax = 30,
                            step = 1,
                        },
                        tankRepeatWarning = {
                            order = 5,
                            name = L.warnings_repeatWarning,
                            desc = L.warnings_tankRepeatWarning_desc,
                            type = "toggle",
                            width = "full",
                        },
                        tankFlash = {
                            order = 6,
                            name = L.warnings_flash,
                            type = "toggle",
                            width = "full",
                        },
                        tankSound = {
                            order = 7,
                            name = L.warnings_sound,
                            type = "toggle",
                            width = "full",
                        },
                        tankSoundFile = {
                            type = "select", dialogControl = 'LSM30_Sound',
                            order = 8,
                            name = L.warnings_soundFile,
                            values = AceGUIWidgetLSMlists.sound,
                            disabled = function() return not C.warnings.tankSound end,
                        },
                        tankSoundChannel = {
                            type = "select",
                            order = 9,
                            name = L.warnings_soundChannel,
                            values = SoundChannels,
                            disabled = function() return not C.warnings.tankSound end,
                        },
                    },
                },
            },
        },
    },
}

SLASH_TC2_SLASHCMD1 = "/tc2"
SLASH_TC2_SLASHCMD2 = "/threatclassic2"
SlashCmdList["TC2_SLASHCMD"] = function(arg)
    arg = arg:lower()

    if arg == "toggle" then
        C.general.hideAlways = not C.general.hideAlways
        CheckStatus();
    elseif arg == "ver" or arg == "version" then
        print("|c00FFAA00"..TC2.addonName.." v"..TC2.version.."|r")
    else
        LibStub("AceConfigDialog-3.0"):Open(TC2.addonName)
    end
end
