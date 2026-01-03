-- DruidPower: Buff management for Druids (like PallyPower)
-- Left-click = Thorns, Right-click = Mark of the Wild
-- Auto-buff keybind only casts Thorns on SELF
local addonName, ns = ...

-- ============================================================================
-- SPELL DATA
-- ============================================================================
local SpellIDs = {
    Thorns = {467, 782, 1075, 8914, 9756, 9910},
    MarkOfTheWild = {1126, 5232, 6756, 5234, 8907, 9884, 9885},
    GiftOfTheWild = {21849, 21850},
}

local SpellNames = {
    Thorns = GetSpellInfo(467),
    MarkOfTheWild = GetSpellInfo(1126),
    GiftOfTheWild = GetSpellInfo(21849),
}

local defaults = {
    enabled = true,
    showWhenSolo = true,
    locked = false,
    buffThorns = true,
    buffMotw = true,
    useGotw = true,
    keybind = "",  -- e.g. "F5" or "CTRL-T"
}

-- ============================================================================
-- STATE
-- ============================================================================
local db
local isDruid = false
local roster = {}  -- roster[class] = {players}
local mainFrame = nil
local classButtons = {}
local playerButtons = {}  -- playerButtons[classIndex] = {buttons}
local autoBuffButton = nil
local myPlayerName = nil  -- Our character's name

-- Keybind category and names (for Key Bindings menu)
DRUIDPOWER_KEYCAT = "DruidPower"
DRUIDPOWER = "DruidPower"
_G["BINDING_NAME_CLICK DruidPowerAutoBuffButton:LeftButton"] = "Auto Buff (MotW All, Thorns Self)"

local CLASS_ORDER = {"WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID"}
local CLASS_COLORS = {
    WARRIOR = {0.78, 0.61, 0.43},
    PALADIN = {0.96, 0.55, 0.73},
    HUNTER = {0.67, 0.83, 0.45},
    ROGUE = {1.0, 0.96, 0.41},
    PRIEST = {1.0, 1.0, 1.0},
    SHAMAN = {0.0, 0.44, 0.87},
    MAGE = {0.41, 0.80, 0.94},
    WARLOCK = {0.58, 0.51, 0.79},
    DRUID = {1.0, 0.49, 0.04},
}

-- ============================================================================
-- UTILITY
-- ============================================================================
local REFRESH_THRESHOLD = 0.35  -- Refresh at 35% duration remaining

local function GetHighestRankSpell(spellList)
    for i = #spellList, 1, -1 do
        local name = GetSpellInfo(spellList[i])
        if name and IsSpellKnown(spellList[i]) then
            return name, spellList[i]
        end
    end
    return nil, nil
end

-- Check if unit has buff with enough duration remaining (>35%)
local function UnitHasBuff(unit, buffName)
    if not unit or not UnitExists(unit) then return false end
    for i = 1, 40 do
        local name, _, _, _, duration, expirationTime = UnitBuff(unit, i)
        if not name then break end
        if name == buffName then
            -- If no duration info, assume it's fine
            if not duration or duration == 0 then return true end
            -- Check if more than 35% remaining
            local remaining = expirationTime - GetTime()
            if remaining > duration * REFRESH_THRESHOLD then
                return true
            else
                return false  -- Needs refresh
            end
        end
    end
    return false
end

local function GetUnitClass(unit)
    if not unit or not UnitExists(unit) then return nil end
    local _, class = UnitClass(unit)
    return class
end

-- ============================================================================
-- ROSTER
-- ============================================================================
local function ScanRoster()
    wipe(roster)
    
    local thornsName = SpellNames.Thorns
    local motwName = SpellNames.MarkOfTheWild
    local gotwName = SpellNames.GiftOfTheWild
    
    local function AddUnit(unit)
        if not UnitExists(unit) then return end
        if UnitIsDeadOrGhost(unit) then return end
        if not UnitIsConnected(unit) then return end
        
        local name = GetUnitName(unit, true)  -- Include realm for cross-realm
        local class = GetUnitClass(unit)
        if not class or not name then return end
        
        local needsThorns = db.buffThorns and not UnitHasBuff(unit, thornsName)
        local needsMotw = db.buffMotw and not UnitHasBuff(unit, motwName) and not UnitHasBuff(unit, gotwName)
        
        if not roster[class] then roster[class] = {} end
        
        table.insert(roster[class], {
            unit = unit,
            name = name,
            class = class,
            needsThorns = needsThorns,
            needsMotw = needsMotw,
        })
    end
    
    if IsInRaid() then
        for i = 1, 40 do AddUnit("raid" .. i) end
    elseif IsInGroup() then
        AddUnit("player")
        for i = 1, 4 do AddUnit("party" .. i) end
    elseif db.showWhenSolo then
        AddUnit("player")
    end
    
    return roster
end

-- Check if self needs Thorns (for auto-buff button)
local function SelfNeedsThorns()
    local thornsName = SpellNames.Thorns
    return db.buffThorns and not UnitHasBuff("player", thornsName)
end

-- Get next target needing MotW (for auto-buff)
local function GetNextMotwTarget()
    local motwName = SpellNames.MarkOfTheWild
    local gotwName = SpellNames.GiftOfTheWild
    
    for _, class in ipairs(CLASS_ORDER) do
        if roster[class] then
            for _, p in ipairs(roster[class]) do
                if p.needsMotw then
                    return p.unit, p.name
                end
            end
        end
    end
    return nil, nil
end

-- ============================================================================
-- MAIN FRAME (not secure, just container)
-- ============================================================================
local function CreateMainFrame()
    mainFrame = CreateFrame("Frame", "DruidPowerFrame", UIParent, "BackdropTemplate")
    mainFrame:SetSize(200, 60)
    mainFrame:SetPoint("CENTER", 0, 200)
    mainFrame:SetMovable(true)
    mainFrame:EnableMouse(true)
    mainFrame:SetClampedToScreen(true)
    mainFrame:SetFrameStrata("MEDIUM")
    
    mainFrame:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 16,
        insets = {left = 4, right = 4, top = 4, bottom = 4}
    })
    mainFrame:SetBackdropColor(0, 0, 0, 0.85)
    mainFrame:SetBackdropBorderColor(0.4, 0.4, 0.4)
    
    mainFrame:RegisterForDrag("LeftButton")
    mainFrame:SetScript("OnDragStart", function(self)
        if not InCombatLockdown() and not db.locked then
            self:StartMoving()
        end
    end)
    mainFrame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
    end)
    
    -- Title
    local title = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", 0, -6)
    title:SetText("|cffFF7D0ADruidPower|r")
    mainFrame.title = title
end

-- ============================================================================
-- AUTO BUFF BUTTON (secure) - MotW on all, Thorns on self only
-- ============================================================================
local function CreateAutoBuffButton()
    autoBuffButton = CreateFrame("Button", "DruidPowerAutoBuffButton", mainFrame, "SecureActionButtonTemplate")
    autoBuffButton:SetSize(180, 22)
    autoBuffButton:SetPoint("TOP", mainFrame, "TOP", 0, -22)
    autoBuffButton:RegisterForClicks("AnyUp")
    
    -- Use macro type for casting
    autoBuffButton:SetAttribute("type1", "macro")
    autoBuffButton:SetAttribute("type2", "macro")
    
    local bg = autoBuffButton:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.2, 0.2, 0.2, 0.9)
    autoBuffButton.bg = bg
    
    local icon = autoBuffButton:CreateTexture(nil, "ARTWORK")
    icon:SetSize(16, 16)
    icon:SetPoint("LEFT", 4, 0)
    icon:SetTexture("Interface\\Icons\\Spell_Nature_Regeneration")
    autoBuffButton.icon = icon
    
    local txt = autoBuffButton:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    txt:SetPoint("LEFT", icon, "RIGHT", 4, 0)
    txt:SetText("|cff00ff00Auto Buff|r")
    autoBuffButton.text = txt
    
    autoBuffButton:SetScript("OnEnter", function(self)
        if not InCombatLockdown() then
            self.bg:SetColorTexture(0.3, 0.3, 0.3, 1)
        end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("DruidPower - Auto Buff")
        GameTooltip:AddLine("Casts MotW/GotW on everyone first", 0.4, 0.7, 1)
        GameTooltip:AddLine("Then Thorns on yourself only", 0.2, 1, 0.2)
        GameTooltip:Show()
    end)
    autoBuffButton:SetScript("OnLeave", function(self)
        if not InCombatLockdown() then
            self.bg:SetColorTexture(0.2, 0.2, 0.2, 0.9)
        end
        GameTooltip:Hide()
    end)
end

-- ============================================================================
-- CLASS BUTTONS (secure)
-- ============================================================================
local function CreateClassButton(classIndex)
    local class = CLASS_ORDER[classIndex]
    local btn = CreateFrame("Button", "DruidPowerClass"..classIndex, mainFrame, "SecureActionButtonTemplate")
    btn:SetSize(180, 22)
    btn:RegisterForClicks("AnyUp")
    
    -- Use macro type for name-based targeting
    btn:SetAttribute("type1", "macro")  -- Left = Thorns
    btn:SetAttribute("type2", "macro")  -- Right = MotW
    
    local r, g, b = unpack(CLASS_COLORS[class] or {0.5, 0.5, 0.5})
    
    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(r * 0.25, g * 0.25, b * 0.25, 0.9)
    btn.bg = bg
    btn.color = {r, g, b}
    
    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetSize(18, 18)
    icon:SetPoint("LEFT", 2, 0)
    icon:SetTexture("Interface\\GLUES\\CHARACTERCREATE\\UI-CHARACTERCREATE-CLASSES")
    local coords = CLASS_ICON_TCOORDS[class]
    if coords then icon:SetTexCoord(unpack(coords)) end
    btn.icon = icon
    
    local txt = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    txt:SetPoint("LEFT", icon, "RIGHT", 4, 0)
    txt:SetTextColor(r, g, b)
    btn.text = txt
    
    local count = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    count:SetPoint("RIGHT", -4, 0)
    btn.count = count
    
    btn.class = class
    btn.classIndex = classIndex
    
    btn:SetScript("OnEnter", function(self)
        if not InCombatLockdown() then
            self.bg:SetColorTexture(self.color[1] * 0.5, self.color[2] * 0.5, self.color[3] * 0.5, 1)
        end
        -- Show player buttons dropdown
        if playerButtons[classIndex] then
            for _, pb in pairs(playerButtons[classIndex]) do
                if pb.inUse then pb:Show() end
            end
        end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
        GameTooltip:AddLine(class:sub(1,1) .. class:sub(2):lower(), r, g, b)
        GameTooltip:AddLine("Hover for player list", 0.7, 0.7, 0.7)
        GameTooltip:AddLine("Left = Thorns, Right = MotW", 0.5, 0.5, 0.5)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function(self)
        if not InCombatLockdown() then
            self.bg:SetColorTexture(self.color[1] * 0.25, self.color[2] * 0.25, self.color[3] * 0.25, 0.9)
        end
        GameTooltip:Hide()
        -- Hide player buttons after delay (check if any are hovered)
        C_Timer.After(0.5, function()
            if playerButtons[classIndex] then
                local anyHovered = self:IsMouseOver()
                for _, pb in pairs(playerButtons[classIndex]) do
                    if pb:IsMouseOver() then anyHovered = true end
                end
                if not anyHovered then
                    for _, pb in pairs(playerButtons[classIndex]) do
                        pb:Hide()
                    end
                end
            end
        end)
    end)
    
    return btn
end

-- ============================================================================
-- PLAYER BUTTONS (secure) - Dropdown style
-- ============================================================================
local function CreatePlayerButton(classIndex, playerIndex)
    local class = CLASS_ORDER[classIndex]
    local btn = CreateFrame("Button", "DruidPowerPlayer"..classIndex.."_"..playerIndex, mainFrame, "SecureActionButtonTemplate")
    btn:SetSize(140, 20)
    btn:RegisterForClicks("AnyUp")
    btn:SetFrameStrata("TOOLTIP")
    
    -- Use macro type for name-based targeting
    btn:SetAttribute("type1", "macro")  -- Left = Thorns
    btn:SetAttribute("type2", "macro")  -- Right = MotW
    
    local r, g, b = unpack(CLASS_COLORS[class] or {1, 1, 1})
    
    -- Background
    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.05, 0.05, 0.05, 0.95)
    btn.bg = bg
    
    -- Border highlight
    local border = btn:CreateTexture(nil, "BORDER")
    border:SetPoint("TOPLEFT", -1, 1)
    border:SetPoint("BOTTOMRIGHT", 1, -1)
    border:SetColorTexture(r * 0.4, g * 0.4, b * 0.4, 0.6)
    btn.border = border
    
    -- Player name
    local txt = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    txt:SetPoint("LEFT", 6, 0)
    txt:SetTextColor(r, g, b)
    btn.text = txt
    
    -- Thorns status icon
    local thornsIcon = btn:CreateTexture(nil, "ARTWORK")
    thornsIcon:SetSize(14, 14)
    thornsIcon:SetPoint("RIGHT", -20, 0)
    thornsIcon:SetTexture("Interface\\Icons\\Spell_Nature_Thorns")
    btn.thornsIcon = thornsIcon
    
    -- MotW status icon
    local motwIcon = btn:CreateTexture(nil, "ARTWORK")
    motwIcon:SetSize(14, 14)
    motwIcon:SetPoint("RIGHT", -4, 0)
    motwIcon:SetTexture("Interface\\Icons\\Spell_Nature_Regeneration")
    btn.motwIcon = motwIcon
    
    btn:SetScript("OnEnter", function(self)
        if not InCombatLockdown() then
            self.bg:SetColorTexture(0.2, 0.2, 0.2, 1)
        end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(self.playerName or "Player", r, g, b)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("|TInterface\\Icons\\Spell_Nature_Thorns:14|t Left-click: Thorns", 0.2, 1, 0.2)
        GameTooltip:AddLine("|TInterface\\Icons\\Spell_Nature_Regeneration:14|t Right-click: MotW", 0.2, 0.6, 1)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function(self)
        if not InCombatLockdown() then
            self.bg:SetColorTexture(0.05, 0.05, 0.05, 0.95)
        end
        GameTooltip:Hide()
        -- Check if we should hide dropdown
        local classBtn = classButtons[classIndex]
        C_Timer.After(0.3, function()
            if classBtn and not classBtn:IsMouseOver() and not self:IsMouseOver() then
                -- Check if any sibling is hovered
                local anyHovered = false
                for _, pb in pairs(playerButtons[classIndex]) do
                    if pb:IsMouseOver() then anyHovered = true end
                end
                if not anyHovered then
                    self:Hide()
                end
            end
        end)
    end)
    
    btn.inUse = false
    btn.classIndex = classIndex
    btn:Hide()
    
    return btn
end

-- ============================================================================
-- UPDATE BUTTONS
-- ============================================================================
local function UpdateButtons()
    if not mainFrame or not isDruid or not db.enabled then
        if mainFrame then mainFrame:Hide() end
        return
    end
    if InCombatLockdown() then return end
    
    ScanRoster()
    
    local thornsSpell = GetHighestRankSpell(SpellIDs.Thorns)
    local motwSpell = GetHighestRankSpell(SpellIDs.MarkOfTheWild)
    local gotwSpell = db.useGotw and GetHighestRankSpell(SpellIDs.GiftOfTheWild)
    local motwToUse = gotwSpell or motwSpell
    
    -- Update auto-buff button: MotW on everyone first, then Thorns on self only
    local nextUnit, nextName = GetNextMotwTarget()
    if nextName and motwToUse then
        -- Someone needs MotW
        local macro = "/cast [@" .. nextName .. ",help,nodead] " .. motwToUse
        autoBuffButton:SetAttribute("macrotext1", macro)
        autoBuffButton:SetAttribute("macrotext2", macro)
        autoBuffButton.text:SetText("|cff6699ffMotW:|r " .. nextName)
        autoBuffButton.icon:SetTexture("Interface\\Icons\\Spell_Nature_Regeneration")
        autoBuffButton.bg:SetColorTexture(0.15, 0.25, 0.4, 0.9)
    elseif SelfNeedsThorns() and thornsSpell then
        -- Everyone has MotW, self needs Thorns
        local macro = "/cast [@player] " .. thornsSpell
        autoBuffButton:SetAttribute("macrotext1", macro)
        autoBuffButton:SetAttribute("macrotext2", macro)
        autoBuffButton.text:SetText("|cff00ff00Thorns (Self)|r")
        autoBuffButton.icon:SetTexture("Interface\\Icons\\Spell_Nature_Thorns")
        autoBuffButton.bg:SetColorTexture(0.25, 0.4, 0.15, 0.9)
    else
        -- All buffed!
        autoBuffButton:SetAttribute("macrotext1", nil)
        autoBuffButton:SetAttribute("macrotext2", nil)
        autoBuffButton.text:SetText("|cff00ff00All Buffed!|r")
        autoBuffButton.icon:SetTexture("Interface\\Icons\\Spell_Nature_Regeneration")
        autoBuffButton.bg:SetColorTexture(0.15, 0.4, 0.15, 0.9)
    end
    
    -- Update class and player buttons
    local yOffset = -48
    local visibleCount = 0
    
    for classIndex, class in ipairs(CLASS_ORDER) do
        local players = roster[class]
        local needCount = 0
        local totalCount = 0
        
        if players then
            totalCount = #players
            for _, p in ipairs(players) do
                if p.needsMotw or p.needsThorns then needCount = needCount + 1 end
            end
        end
        
        -- Create class button if needed
        if not classButtons[classIndex] then
            classButtons[classIndex] = CreateClassButton(classIndex)
        end
        
        -- Create player button array if needed
        if not playerButtons[classIndex] then
            playerButtons[classIndex] = {}
        end
        
        local classBtn = classButtons[classIndex]
        
        -- Show class if there are ANY players (not just needing buffs)
        if players and totalCount > 0 then
            visibleCount = visibleCount + 1
            
            classBtn:ClearAllPoints()
            classBtn:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 10, yOffset)
            
            -- Find first player needing buff for class button click
            local firstName
            for _, p in ipairs(players) do
                if p.needsMotw or p.needsThorns then
                    firstName = p.name
                    break
                end
            end
            
            -- Set class button macros (casts on first needing player)
            if firstName then
                if thornsSpell then
                    classBtn:SetAttribute("macrotext1", "/cast [@" .. firstName .. ",help,nodead] " .. thornsSpell)
                end
                if motwToUse then
                    classBtn:SetAttribute("macrotext2", "/cast [@" .. firstName .. ",help,nodead] " .. motwToUse)
                end
            else
                classBtn:SetAttribute("macrotext1", nil)
                classBtn:SetAttribute("macrotext2", nil)
            end
            
            -- Class name display
            local className = class:sub(1,1) .. class:sub(2):lower()
            classBtn.text:SetText(className)
            
            -- Show count (red/yellow for needs, green for fully buffed)
            if needCount > 0 then
                classBtn.count:SetText("|cffff5555" .. needCount .. "|r/" .. totalCount)
            else
                classBtn.count:SetText("|cff00ff00" .. totalCount .. "|r")
            end
            classBtn:Show()
            
            -- Update player buttons (show ALL players, not just needing buffs)
            local pIndex = 0
            for _, p in ipairs(players) do
                pIndex = pIndex + 1
                
                if not playerButtons[classIndex][pIndex] then
                    playerButtons[classIndex][pIndex] = CreatePlayerButton(classIndex, pIndex)
                end
                
                local pBtn = playerButtons[classIndex][pIndex]
                pBtn:ClearAllPoints()
                pBtn:SetPoint("TOPLEFT", classBtn, "TOPRIGHT", 4, -(pIndex - 1) * 22)
                
                pBtn.playerName = p.name
                
                -- Truncate long names
                local displayName = p.name
                if #displayName > 12 then
                    displayName = displayName:sub(1, 11) .. ".."
                end
                pBtn.text:SetText(displayName)
                
                -- Set player button macros (always set for all players)
                if thornsSpell then
                    pBtn:SetAttribute("macrotext1", "/cast [@" .. p.name .. ",help,nodead] " .. thornsSpell)
                else
                    pBtn:SetAttribute("macrotext1", nil)
                end
                if motwToUse then
                    pBtn:SetAttribute("macrotext2", "/cast [@" .. p.name .. ",help,nodead] " .. motwToUse)
                else
                    pBtn:SetAttribute("macrotext2", nil)
                end
                
                -- Show/hide icons based on what's needed (red = needs, green = has)
                if p.needsThorns then
                    pBtn.thornsIcon:SetVertexColor(1, 0.3, 0.3)
                    pBtn.thornsIcon:SetAlpha(1)
                else
                    pBtn.thornsIcon:SetVertexColor(0.3, 1, 0.3)
                    pBtn.thornsIcon:SetAlpha(0.7)
                end
                if p.needsMotw then
                    pBtn.motwIcon:SetVertexColor(1, 0.3, 0.3)
                    pBtn.motwIcon:SetAlpha(1)
                else
                    pBtn.motwIcon:SetVertexColor(0.3, 1, 0.3)
                    pBtn.motwIcon:SetAlpha(0.7)
                end
                
                pBtn.inUse = true
                pBtn:Hide()  -- Hidden until hovering class button
            end
            
            -- Hide unused player buttons
            for i = pIndex + 1, #playerButtons[classIndex] do
                playerButtons[classIndex][i].inUse = false
                playerButtons[classIndex][i]:Hide()
            end
            
            yOffset = yOffset - 24
        else
            classBtn:Hide()
            -- Hide all player buttons for this class
            for _, pBtn in pairs(playerButtons[classIndex]) do
                pBtn.inUse = false
                pBtn:Hide()
            end
        end
    end
    
    -- Resize and show main frame
    mainFrame:SetSize(200, 52 + visibleCount * 24)
    mainFrame:Show()
end

-- ============================================================================
-- KEYBIND (using CLICK binding, no override needed)
-- ============================================================================
local function BindKeys()
    -- Using CLICK binding format, WoW handles this automatically
end

local function UnbindKeys()
    -- Using CLICK binding format, WoW handles this automatically
end

-- ============================================================================
-- EVENTS
-- ============================================================================
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("UNIT_AURA")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("UPDATE_BINDINGS")

local timer = nil
local function ScheduleUpdate()
    if timer or InCombatLockdown() then return end
    timer = C_Timer.After(0.3, function()
        timer = nil
        UpdateButtons()
    end)
end

events:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" and arg1 == addonName then
        DruidPowerDB = DruidPowerDB or {}
        db = setmetatable(DruidPowerDB, {__index = defaults})
        
        local _, class = UnitClass("player")
        isDruid = (class == "DRUID")
        
        if isDruid then
            CreateMainFrame()
            CreateAutoBuffButton()
            myPlayerName = UnitName("player")
            BindKeys()
            print("|cffFF7D0ADruidPower|r loaded.")
            print("  Left-click = |cff00ff00Thorns|r, Right-click = |cff6699ffMotW|r")
            print("  Set keybind in: Key Bindings > DruidPower")
        end
    elseif event == "UPDATE_BINDINGS" then
        if isDruid then BindKeys() end
    elseif event == "PLAYER_ENTERING_WORLD" or event == "GROUP_ROSTER_UPDATE" 
           or event == "UNIT_AURA" or event == "PLAYER_REGEN_ENABLED" then
        ScheduleUpdate()
    end
end)

-- ============================================================================
-- SLASH COMMANDS
-- ============================================================================
SLASH_DRUIDPOWER1 = "/druidpower"
SLASH_DRUIDPOWER2 = "/dp"

SlashCmdList["DRUIDPOWER"] = function(msg)
    local cmd = msg:lower():match("^(%S*)") or ""
    
    if cmd == "" or cmd == "toggle" then
        db.enabled = not db.enabled
        print("|cffFF7D0ADruidPower|r: " .. (db.enabled and "Enabled" or "Disabled"))
        ScheduleUpdate()
    elseif cmd == "lock" then
        db.locked = not db.locked
        print("|cffFF7D0ADruidPower|r: " .. (db.locked and "Locked" or "Unlocked"))
    elseif cmd == "thorns" then
        db.buffThorns = not db.buffThorns
        print("|cffFF7D0ADruidPower|r: Thorns " .. (db.buffThorns and "ON" or "OFF"))
        ScheduleUpdate()
    elseif cmd == "motw" then
        db.buffMotw = not db.buffMotw
        print("|cffFF7D0ADruidPower|r: MotW " .. (db.buffMotw and "ON" or "OFF"))
        ScheduleUpdate()
    elseif cmd == "gotw" then
        db.useGotw = not db.useGotw
        print("|cffFF7D0ADruidPower|r: GotW " .. (db.useGotw and "ON" or "OFF"))
        ScheduleUpdate()
    else
        print("|cffFF7D0ADruidPower|r commands:")
        print("  /dp - toggle addon")
        print("  /dp lock - lock/unlock frame")
        print("  /dp thorns - toggle Thorns tracking")
        print("  /dp motw - toggle MotW tracking")
        print("  /dp gotw - toggle GotW usage")
    end
end
