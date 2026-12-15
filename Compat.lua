-- TinyCasterStats Compatibility Layer
-- Provides version-specific API wrappers for different WoW versions

local Compat = {}
TinyCasterStats = TinyCasterStats or {}
TinyCasterStats.Compat = Compat

-- Version detection
local function GetWoWVersion()
    local version, build, date, tocVersion = GetBuildInfo()
    local projectID = WOW_PROJECT_ID or 0

    -- WOW_PROJECT_ID constants:
    -- WOW_PROJECT_MAINLINE = 1 (Retail)
    -- WOW_PROJECT_CLASSIC = 2 (Classic)
    -- WOW_PROJECT_BURNING_CRUSADE_CLASSIC = 5 (TBC Classic)
    -- WOW_PROJECT_WRATH_CLASSIC = 11 (Wrath Classic)
    -- WOW_PROJECT_CATACLYSM_CLASSIC = 14 (Cata Classic)
    -- WOW_PROJECT_MOP_CLASSIC = 16 (MoP Classic, older clients)
    -- WOW_PROJECT_CAMELOT = 18 (WoW Forever)
    -- WOW_PROJECT_MISTS_CLASSIC = 19 (MoP Classic)

    if projectID == 1 then
        return "RETAIL"
    elseif projectID == 2 then
        return "CLASSIC"
    elseif projectID == 5 then
        return "TBC_CLASSIC"
    elseif projectID == 11 then
        return "WRATH_CLASSIC"
    elseif projectID == 14 then
        return "CATA_CLASSIC"
    elseif projectID == 16 or projectID == 19 then
        return "MOP_CLASSIC"
    elseif projectID == 18 then
        return "FOREVER"
    else
        -- Fallback: try to detect from tocVersion
        if tocVersion >= 120000 then
            return "RETAIL"
        elseif tocVersion >= 50000 then
            return "MOP_CLASSIC"
        elseif tocVersion >= 40000 then
            return "CATA_CLASSIC"
        elseif tocVersion >= 30000 then
            return "WRATH_CLASSIC"
        elseif tocVersion >= 20000 then
            return "TBC_CLASSIC"
        elseif tocVersion >= 16000 then
            return "FOREVER"
        elseif tocVersion >= 10000 then
            return "CLASSIC"
        else
            return "UNKNOWN"
        end
    end
end

local WoWVersion = GetWoWVersion()
Compat.WoWVersion = WoWVersion

-- Specializations exist on these clients only
local HAS_SPEC = WoWVersion == "RETAIL" or WoWVersion == "MOP_CLASSIC" or WoWVersion == "FOREVER"

-- Secret values (Midnight and WoW Forever): stat getters can return values
-- that addons must not compare or calculate with. issecretvalue does not
-- exist on older clients.
local issecretvalue = issecretvalue or function() return false end

-- Returns nil if the arguments of pcall failed or any result is secret
local function CheckResults(ok, ...)
    if not ok then
        return nil
    end
    for i = 1, select("#", ...) do
        if issecretvalue((select(i, ...))) then
            return nil
        end
    end
    return ...
end

-- Helper function to safely call APIs, returns the first result
-- (nil if the function is missing, errors or returns a secret value)
local function SafeCall(func, ...)
    if func then
        return (CheckResults(pcall(func, ...)))
    end
    return nil
end

-- Same as SafeCall, but returns all results
local function SafeCallMulti(func, ...)
    if func then
        return CheckResults(pcall(func, ...))
    end
    return nil
end

-- Remembers the last readable results per key. While a stat is unreadable
-- (secret in combat) the last known values are returned instead.
local lastKnown = {}
local function Keep(key, ...)
    if (...) ~= nil then
        lastKnown[key] = { n = select("#", ...), ... }
        return ...
    end
    local last = lastKnown[key]
    if last then
        return unpack(last, 1, last.n)
    end
    return ...
end

-- True while unit stats are returned as secret values
function Compat.StatsAreSecret()
    local func = C_Secrets and C_Secrets.ShouldUnitStatsBeSecret
    return func and SafeCall(func) or false
end

-- Looks up an API in C_SpecializationInfo first, then as a legacy global
local function GetSpecAPI(name)
    local info = C_SpecializationInfo
    return (info and info[name]) or _G[name]
end

-- Spell Power / Spell Damage
function Compat.GetSpellPower()
    -- Use GetSpellBonusDamage for all versions (works across all WoW versions)
    local spelldamage
    for i = 2, 7 do
        local damage = SafeCall(GetSpellBonusDamage, i)
        if damage and (not spelldamage or damage > spelldamage) then
            spelldamage = damage
        end
    end
    local healing = SafeCall(GetSpellBonusHealing)
    if healing and (not spelldamage or healing > spelldamage) then
        spelldamage = healing
    end
    return Keep("spellpower", spelldamage) or 0
end

-- Crit Chance (spell)
function Compat.GetCritChance(isSpell)
    if isSpell then
        local critchance
        for i = 2, 7 do
            local crit = SafeCall(GetSpellCritChance, i)
            if crit and (not critchance or crit > critchance) then
                critchance = crit
            end
        end
        return Keep("spellcrit", critchance) or 0
    end
    return 0
end

-- Haste
function Compat.GetHaste()
    -- UnitSpellHaste returns a percentage, e.g. 15.5 for 15.5% haste
    local hasteperc = Keep("hasteperc", SafeCall(UnitSpellHaste, "player")) or 0
    -- Haste rating that corresponds to the total haste percentage
    local CR = Keep("hasterating", SafeCall(GetCombatRating, CR_HASTE_SPELL)) or 0
    local CRB = Keep("hastebonus", SafeCall(GetCombatRatingBonus, CR_HASTE_SPELL)) or 0
    local haste = 0
    if CRB > 0 and CR > 0 and hasteperc > 0 then
        haste = CR / CRB * hasteperc
    end
    return math.floor(haste + 0.5), string.format("%.2f", hasteperc)
end

-- Mastery
function Compat.GetMastery()
    if Compat.HasMastery() then
        local mastery = Keep("mastery", SafeCall(GetMasteryEffect))
        if mastery then
            return string.format("%.2f", mastery)
        end
    end
    return nil
end

-- Versatility
function Compat.GetVersatility()
    if Compat.HasVersatility() then
        -- Retail: Use GetCombatRating with versatility ID
        local rating = Keep("versatility", SafeCall(GetCombatRating, 29)) or 0
        return string.format("%.2f", rating / 130)
    else
        return nil
    end
end

-- Mana Regeneration
function Compat.GetManaRegen()
    local base, casting = Keep("manaregen", SafeCallMulti(GetManaRegen))
    return base or 0, casting or 0
end

-- Specialization
function Compat.GetActiveSpecGroup()
    if HAS_SPEC then
        local group = SafeCall(GetSpecAPI("GetActiveSpecGroup"))
        if group == 1 or group == 2 then
            return group
        end
    end
    -- Classic: Always return 1 (no dual spec)
    return 1
end

-- Check if API is available
function Compat.HasMastery()
    -- WoW Forever has no mastery
    return WoWVersion == "RETAIL" or WoWVersion == "MOP_CLASSIC"
end

function Compat.HasHasteRating()
    -- WoW Forever only knows haste as a percentage
    return WoWVersion ~= "FOREVER"
end

function Compat.HasFiveSecondRule()
    -- Classic Era, TBC, Wrath and WoW Forever: spending mana on a spell
    -- interrupts the spirit regeneration for 5 seconds. The other clients
    -- switch on combat.
    return WoWVersion == "CLASSIC" or WoWVersion == "TBC_CLASSIC"
        or WoWVersion == "WRATH_CLASSIC" or WoWVersion == "FOREVER"
end

-- True if the value is secret and must not be compared or calculated with
function Compat.IsSecret(value)
    return issecretvalue(value) and true or false
end

-- Current mana of the player, nil while it is unreadable (secret value)
function Compat.GetPlayerMana()
    return SafeCall(UnitPower, "player", 0)
end

-- True if the spell has a mana cost. Used while the mana itself is
-- unreadable; an unreadable cost counts as a mana cost.
function Compat.SpellCostsMana(spellID)
    if issecretvalue(spellID) then
        return true
    end
    local costs = SafeCall((C_Spell and C_Spell.GetSpellPowerCost) or GetSpellPowerCost, spellID)
    if type(costs) ~= "table" then
        return false
    end
    for _, info in pairs(costs) do
        local powerType, cost = info.type, info.cost
        if issecretvalue(powerType) or issecretvalue(cost) then
            return true
        end
        if powerType == 0 and (cost or 0) > 0 then
            return true
        end
    end
    return false
end

function Compat.HasVersatility()
    -- WoW Forever has no versatility
    return WoWVersion == "RETAIL"
end

return Compat
