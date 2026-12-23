-- VrashPartySlots: shows free bag slots and gold for each group member who also runs this addon.

local PREFIX = "PBSLOTS"
local db
local others = {}          -- [firstName] = { free = slots, gold = wholeGold } reported by other players
local pendingTimer, pending       -- pendingTimer = { handle, due }
local BAG_DELAY = 5               -- seconds to wait after a bag change before re-sending
local GROUP_DELAY = 2             -- seconds after roster/login changes (so newcomers fill in quickly)

---------------------------------------------------------------------
-- Counting our own free slots (general-purpose bags only)
---------------------------------------------------------------------
local function CountFree()
    local free = 0
    local lastBag = NUM_BAG_SLOTS or 4
    for bag = 0, lastBag do
        local numFree, bagType = C_Container.GetContainerNumFreeSlots(bag)
        if numFree and (bagType == nil or bagType == 0) then
            free = free + numFree
        end
    end
    return free
end

---------------------------------------------------------------------
-- Roster helpers
---------------------------------------------------------------------
local function ShortName(name)
    if not name then return nil end
    return name:match("^[^-]+") or name     -- first name only: strips "-Realm"
end

-- Returns a list of first names, plus a [name] = classFile lookup (e.g. "MAGE") for coloring
local function GetRosterNames()
    local names, classes = {}, {}
    local function add(unit)
        local name = ShortName(GetUnitName(unit, true))
        if not name then return end
        names[#names + 1] = name
        classes[name] = select(2, UnitClass(unit))
    end
    add("player")
    if IsInRaid() then
        for i = 1, GetNumGroupMembers() do
            local unit = "raid" .. i
            if UnitExists(unit) and not UnitIsUnit(unit, "player") then add(unit) end
        end
    elseif IsInGroup() then
        for i = 1, GetNumSubgroupMembers() do
            local unit = "party" .. i
            if UnitExists(unit) then add(unit) end
        end
    end
    return names, classes
end

local function GetChannel()
    if LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
        return "INSTANCE_CHAT"
    elseif IsInRaid() then
        return "RAID"
    elseif IsInGroup() then
        return "PARTY"
    end
end

-- Defaults for the options in the /vrash settings window (saved values live in db)
local DEFAULTS = {
    warnSlots = 10,     -- orange at or below this many free slots
    critSlots = 4,      -- dark red at or below this many free slots
    nameMax   = 8,      -- names longer than this are cut short with ".."
    locked    = false,  -- true = window can't be dragged
    shareGold = true,   -- false = only free slots are sent to the group
}

local function Setting(key)
    if db and db[key] ~= nil then return db[key] end
    return DEFAULTS[key]
end

local WARN_COLOR = "ff8000"   -- orange
local CRIT_COLOR = "cc0000"   -- dark red

local function MyGold()
    return math.floor((GetMoney() or 0) / 10000)   -- GetMoney() is in copper
end

local function GetEntry(name)
    if name == ShortName(GetUnitName("player", true)) then
        return CountFree(), MyGold()
    end
    local e = others[name]
    if e then return e.free, e.gold end
end

local function ClassColored(text, classFile)
    local c = classFile and ((C_ClassColor and C_ClassColor.GetClassColor(classFile))
        or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]))
    if not c then return text end
    return string.format("|cff%02x%02x%02x%s|r",
        math.floor(c.r * 255 + 0.5), math.floor(c.g * 255 + 0.5), math.floor(c.b * 255 + 0.5), text)
end

-- Missing-addon detection: a player who hasn't sent us anything within NO_ADDON_WAIT
-- seconds of first appearing in the group is marked "no addon".
local NO_ADDON_WAIT = 10
local GREY = "808080"
local firstSeen = {}   -- [name] = GetTime() when they first showed up in our roster

local function Grey(s) return "|cff" .. GREY .. s .. "|r" end

local function HasNoAddon(name)
    if name == ShortName(GetUnitName("player", true)) or others[name] then return false end
    local seen = firstSeen[name]
    return seen ~= nil and (GetTime() - seen) >= NO_ADDON_WAIT
end

local function Truncate(s, max)
    -- Count characters, not bytes, so accented names (multi-byte UTF-8) cut cleanly
    local count, cutAt = 0, nil
    for pos in s:gmatch("()[%z\1-\127\194-\244][\128-\191]*") do
        count = count + 1
        if count == max + 1 then cutAt = pos end
    end
    if not cutAt then return s end
    return s:sub(1, cutAt - 1) .. ".."
end

-- Returns the three table cells for one player: name (class colored), gold, free slots.
-- fullName = true skips the name length limit (used by /vrashslots print).
local function FormatCells(name, classFile, fullName)
    local shown = name:match("^%S+") or name   -- display first name only; full name stays the lookup key
    if not fullName then shown = Truncate(shown, Setting("nameMax")) end
    if HasNoAddon(name) then
        -- No gold/slot cells; the 4th value is one label that spans both columns
        return ClassColored(shown, classFile), nil, nil, Grey("no addon")
    end
    local free, gold = GetEntry(name)
    local goldText = "?"
    if gold then
        goldText = BreakUpLargeNumbers and BreakUpLargeNumbers(gold) or tostring(gold)
    elseif free then
        goldText = Grey("-")   -- they sent slots but chose not to share gold
    end
    local slotText = free and tostring(free) or "?"
    if free then
        if free <= Setting("critSlots") then
            slotText = "|cff" .. CRIT_COLOR .. slotText .. "|r"
        elseif free <= Setting("warnSlots") then
            slotText = "|cff" .. WARN_COLOR .. slotText .. "|r"
        end
    end
    return ClassColored(shown, classFile), goldText, slotText
end

---------------------------------------------------------------------
-- Display
---------------------------------------------------------------------
local frame = CreateFrame("Frame", "VrashPartySlotsFrame", UIParent, "BackdropTemplate")
local MIN_WIDTH = 175
frame:SetSize(MIN_WIDTH, 68)
frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
frame:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
frame:SetBackdropColor(0, 0, 0, 0.7)
frame:SetClampedToScreen(true)
frame:SetMovable(true)
frame:EnableMouse(true)
frame:RegisterForDrag("LeftButton")
frame:SetScript("OnDragStart", function(self)
    if not InCombatLockdown() and not Setting("locked") then self:StartMoving() end
end)
frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    if db then
        local point, _, relPoint, x, y = self:GetPoint()
        db.pos = { point, relPoint, x, y }
    end
end)
frame:Hide()

-- Accordion header buttons: a +/- icon and a label, clickable as one. Dragging one moves the
-- window as usual (buttons would otherwise swallow the drag).
local ICON_W = 16   -- icon (14) + gap (2)

local function MakeAccordion(label)
    local b = CreateFrame("Button", nil, frame)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(14, 14)
    b.icon:SetPoint("LEFT", 0, 0)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.text:SetPoint("LEFT", b.icon, "RIGHT", ICON_W - 14, 0)
    b.text:SetText(label)
    b:SetHighlightTexture("Interface\\Buttons\\UI-PlusButton-Hilight", "ADD")
    b:GetHighlightTexture():SetAllPoints(b.icon)
    b:SetSize(ICON_W + b.text:GetStringWidth() + 2, 16)
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnDragStart", function() frame:GetScript("OnDragStart")(frame) end)
    b:SetScript("OnDragStop", function() frame:GetScript("OnDragStop")(frame) end)
    b.SetOpen = function(self, open)
        self.icon:SetTexture(open and "Interface\\Buttons\\UI-MinusButton-Up"
            or "Interface\\Buttons\\UI-PlusButton-Up")
    end
    return b
end

-- Version comes from the ## Version line in the .toc
local GetMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
local version = GetMeta and GetMeta("VrashPartySlots", "Version") or "?"
-- Releases fill this from the git tag ("v0.8" -> "0.8"); a copy straight from the repo shows "dev"
version = version:find("^@") and "dev" or version:gsub("^v", "")

-- The title doubles as the group table's accordion header
local groupToggle = MakeAccordion("Free bag slots v" .. version)
groupToggle:SetPoint("TOPLEFT", frame, "TOPLEFT", 6, -5)
groupToggle:SetOpen(true)
local title = groupToggle.text

-- Table: a header row (Name / Gold / Slots) above three multi-line columns.
-- Each column is one font string; rows line up because they share the same font.
local COL_GAP = 14   -- horizontal space between columns

local function MakeCell(template, justify)
    local fs = frame:CreateFontString(nil, "OVERLAY", template)
    fs:SetJustifyH(justify)
    return fs
end

local headName = MakeCell("GameFontNormalSmall", "LEFT")
local headGold = MakeCell("GameFontNormalSmall", "RIGHT")
local headSlot = MakeCell("GameFontNormalSmall", "RIGHT")
headName:SetText("Name")
headGold:SetText("Gold")
headSlot:SetText("Slots")
headName:SetPoint("TOPLEFT", title, "BOTTOMLEFT", -ICON_W + 2, -5)   -- line up under the +/- icon

-- One set of cells per player row, created as the group grows and reused after.
-- "span" is a single label stretched across Gold + Slots (used for "no addon").
local ROW_H = 12   -- height of each player row
local rows = {}

local function GetRow(i)
    local r = rows[i]
    if not r then
        r = {
            name = MakeCell("GameFontHighlightSmall", "LEFT"),
            gold = MakeCell("GameFontHighlightSmall", "RIGHT"),
            slot = MakeCell("GameFontHighlightSmall", "RIGHT"),
            span = MakeCell("GameFontHighlightSmall", "LEFT"),
        }
        r.name:SetPoint("TOPLEFT", headName, "BOTTOMLEFT", 0, -3 - (i - 1) * ROW_H)
        rows[i] = r
    end
    return r
end

-- Thin line under the header row
local headLine = frame:CreateTexture(nil, "ARTWORK")
headLine:SetHeight(1)
headLine:SetColorTexture(1, 0.82, 0, 0.35)
headLine:SetPoint("TOPLEFT", headName, "BOTTOMLEFT", 0, -1)
headLine:SetPoint("RIGHT", headSlot, "RIGHT", 0, 0)

-- Camera distance +/- buttons, top-right corner of the window
local ZOOM_MIN, ZOOM_MAX, ZOOM_STEP = 1.0, 2.6, 0.3   -- adjust if your client allows a different range

local function AdjustZoom(delta)
    local current = tonumber(GetCVar("cameraDistanceMaxZoomFactor")) or 1.9
    local target = math.min(ZOOM_MAX, math.max(ZOOM_MIN, current + delta))
    SetCVar("cameraDistanceMaxZoomFactor", target)
    print(string.format("VrashPartySlots: camera max zoom factor %.1f", tonumber(GetCVar("cameraDistanceMaxZoomFactor")) or target))
end

local function MakeZoomButton(label, tip, delta, point, relativeTo, relPoint, x, y)
    local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    b:SetSize(18, 18)
    b:SetPoint(point, relativeTo, relPoint, x, y)
    b:SetText(label)
    b:RegisterForClicks("LeftButtonUp")
    b:SetScript("OnClick", function() AdjustZoom(delta) end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(tip)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    return b
end

-- The button art has transparent padding at its edges, so butting them together still leaves
-- a visible gap; overlap them by this many pixels instead (raise it to pull them closer).
local ZOOM_OVERLAP = 4

local plusButton  = MakeZoomButton("+", "Increase max camera distance", ZOOM_STEP,  "TOPRIGHT", frame,      "TOPRIGHT", -6, -5)
local minusButton = MakeZoomButton("-", "Decrease max camera distance", -ZOOM_STEP, "TOPRIGHT", plusButton, "TOPLEFT",  ZOOM_OVERLAP, 0)

-- Collapsible "tools" section at the bottom of the window (weapon swap + target row).
-- Closed by default; click the +/- header to open it. It holds secure buttons, which the
-- game won't let addons show or hide in combat, so it can only be toggled out of combat.
local ROW_AREA = 80    -- height of the tools section when open (weapon sets + target row)
local TOGGLE_H = 18    -- height of the +/- header row

local tools = CreateFrame("Frame", nil, frame)
tools:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
tools:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
tools:SetHeight(ROW_AREA)
tools:Hide()

local toolsToggle = MakeAccordion("Weapon swap & target")
toolsToggle:SetOpen(false)

-- Target-by-name row, bottom of the tools section.
-- Targeting is a protected action, so the button is a secure button that runs "/tar <text>".
-- Secure attributes can't change in combat, so the typed text applies once combat ends.
local targetButton = CreateFrame("Button", "VrashPartySlotsTargetButton", tools,
    "UIPanelButtonTemplate, SecureActionButtonTemplate")
targetButton:SetSize(52, 20)
targetButton:SetPoint("BOTTOMRIGHT", tools, "BOTTOMRIGHT", -6, 6)
targetButton:SetText("Target")
targetButton:RegisterForClicks("AnyUp", "AnyDown")
targetButton:SetAttribute("type", "macro")
targetButton:SetAttribute("macrotext", "")

local targetBox = CreateFrame("EditBox", nil, tools, "InputBoxTemplate")
targetBox:SetHeight(20)
targetBox:SetPoint("BOTTOMLEFT", tools, "BOTTOMLEFT", 14, 6)
targetBox:SetPoint("RIGHT", targetButton, "LEFT", -6, 0)
targetBox:SetAutoFocus(false)
targetBox:SetMaxLetters(40)

local function SyncMacro()
    if InCombatLockdown() then return false end
    local name = strtrim(targetBox:GetText() or "")
    targetButton:SetAttribute("macrotext", name ~= "" and ("/tar " .. name) or "")
    return true
end

targetBox:SetScript("OnTextChanged", function() SyncMacro() end)
targetBox:SetScript("OnEnterPressed", function(self)
    if not SyncMacro() then
        print("VrashPartySlots: text changes apply after combat.")
    end
    self:ClearFocus()   -- then click Target
end)
targetBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

---------------------------------------------------------------------
-- Weapon swap: two weapon sets, each with a Main Hand and an Off Hand slot, plus a
-- secure "Swap" button. E.g. Set 1 = two-hander, Set 2 = one-hander + shield.
-- Drag a weapon from your bags onto a slot; right-click a slot to clear it.
-- Swap runs "/equipslot" lines for the other set and flips between the sets inside a
-- secure snippet, so it works in combat. Sets can only be edited out of combat.
-- The set you're wearing gets a green border and label.
---------------------------------------------------------------------
local SLOT_SIZE = 22
local BOX_PAD = 2
local MAIN, OFF = 16, 17   -- inventory slot IDs
local SLOT_ACCEPTS = {
    main = { INVTYPE_WEAPON = true, INVTYPE_2HWEAPON = true, INVTYPE_WEAPONMAINHAND = true },
    off  = { INVTYPE_WEAPON = true, INVTYPE_WEAPONOFFHAND = true, INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true },
}
local EMPTY_ICON = {
    main = "Interface\\Paperdoll\\UI-PaperDoll-Slot-MainHand",
    off  = "Interface\\Paperdoll\\UI-PaperDoll-Slot-SecondaryHand",
}
local SLOT_LABEL = { main = "Main Hand", off = "Off Hand" }
local GetInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
local GetInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local function CharKey()
    return (UnitName("player") or "?") .. "-" .. (GetRealmName() or "?")
end

local function EquipLoc(itemID)
    return itemID and select(4, GetInstant(itemID))
end

local function IsTwoHander(itemID)
    return EquipLoc(itemID) == "INVTYPE_2HWEAPON"
end

-- Per-character { [1] = { main = itemID, off = itemID }, [2] = { ... } }
local function GetSets()
    db.weaponSets = db.weaponSets or {}
    local key = CharKey()
    local sets = db.weaponSets[key]
    if not sets then
        sets = { {}, {} }
        -- Carry over weapons saved by 0.7, which had one slot per set
        local old = db.weapons and db.weapons[key]
        if old then
            for i = 1, 2 do
                local id = old[i]
                if id then
                    if SLOT_ACCEPTS.main[EquipLoc(id)] then sets[i].main = id else sets[i].off = id end
                end
            end
            db.weapons[key] = nil
        end
        db.weaponSets[key] = sets
    end
    return sets
end

-- A set counts as worn when every weapon in it is equipped in its slot
local function IsSetWorn(set)
    if not set.main and not set.off then return false end
    if set.main and GetInventoryItemID("player", MAIN) ~= set.main then return false end
    if set.off and GetInventoryItemID("player", OFF) ~= set.off then return false end
    return true
end

local swapButton = CreateFrame("Button", "VrashPartySlotsSwapButton", tools,
    "UIPanelButtonTemplate, SecureActionButtonTemplate")
swapButton:SetSize(44, 20)
swapButton:SetText("Swap")
swapButton:SetAttribute("type", "macro")
swapButton:SetAttribute("macrotext", "")

-- Runs securely before each click: pick the set to equip next, then flip for the following click
local swapHeader = CreateFrame("Frame", nil, frame, "SecureHandlerBaseTemplate")
swapHeader:WrapScript(swapButton, "OnClick", [[
    local n = self:GetAttribute("vpb-next") or 1
    local macro = self:GetAttribute("vpb-macro" .. n)
    if not macro then
        n = 3 - n
        macro = self:GetAttribute("vpb-macro" .. n)
    end
    if not macro then return false end
    self:SetAttribute("macrotext", macro)
    self:SetAttribute("vpb-next", 3 - n)
]])

swapButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Swap weapon sets")
    GameTooltip:AddLine("Next: Set " .. (self:GetAttribute("vpb-next") or 1), 1, 1, 1)
    GameTooltip:Show()
end)
swapButton:SetScript("OnLeave", GameTooltip_Hide)

local function ItemArg(id)
    return GetInfo(id) or ("item:" .. id)   -- equip by name; item:ID if not cached yet
end

local function SetMacro(set)
    local lines = {}
    if set.main then lines[#lines + 1] = "/equipslot " .. MAIN .. " " .. ItemArg(set.main) end
    if set.off then lines[#lines + 1] = "/equipslot " .. OFF .. " " .. ItemArg(set.off) end
    return #lines > 0 and table.concat(lines, "\n") or nil
end

local setBoxes = {}

local function UpdateWeaponSlots()
    if not db then return end
    local sets = GetSets()
    for i, box in ipairs(setBoxes) do
        local set = sets[i]
        for _, which in ipairs({ "main", "off" }) do
            local icon = set[which] and select(5, GetInstant(set[which]))
            box[which].icon:SetTexture(icon or EMPTY_ICON[which])
            box[which].icon:SetAlpha(icon and 1 or 0.5)
        end
        box.off:SetAlpha(IsTwoHander(set.main) and 0.25 or 1)   -- a two-hander fills both hands
        if IsSetWorn(set) then
            box:SetBackdropBorderColor(0.1, 1, 0.1, 1)
            box.label:SetTextColor(0.1, 1, 0.1)
        else
            box:SetBackdropBorderColor(0.4, 0.4, 0.4, 0.8)
            box.label:SetTextColor(0.7, 0.7, 0.7)
        end
    end
end

-- Push both sets into the secure button (out of combat only)
local function SyncSwap()
    if not db or InCombatLockdown() then return end
    local sets = GetSets()
    for i = 1, 2 do
        swapButton:SetAttribute("vpb-macro" .. i, SetMacro(sets[i]))
    end
    -- Next press equips whichever set isn't currently worn
    swapButton:SetAttribute("vpb-next", IsSetWorn(sets[1]) and 2 or 1)
    -- Register for one click direction only, matching how secure buttons fire,
    -- so the snippet above flips exactly once per press
    swapButton:RegisterForClicks(GetCVarBool("ActionButtonUseKeyDown") and "AnyDown" or "AnyUp")
end

local function SetSlot(i, which, itemID)
    if InCombatLockdown() then
        print("VrashPartySlots: can't change the weapon sets during combat - try again after. (The Swap button itself still works in combat.)")
        return
    end
    local set = GetSets()[i]
    set[which] = itemID
    if which == "main" and IsTwoHander(itemID) then set.off = nil end
    UpdateWeaponSlots()
    SyncSwap()
end

local function DropOnSlot(i, which)
    local kind, itemID = GetCursorInfo()
    if kind ~= "item" or not itemID then return end
    local loc = EquipLoc(itemID)
    if not SLOT_ACCEPTS[which][loc] then
        -- Dropped a shield on Main Hand (or a two-hander on Off Hand): use the right slot instead
        local other = (which == "main") and "off" or "main"
        if not SLOT_ACCEPTS[other][loc] then
            print("VrashPartySlots: that can't go in a weapon slot.")
            return
        end
        which = other
    end
    if which == "off" and IsTwoHander(GetSets()[i].main) then
        print("VrashPartySlots: Set " .. i .. " has a two-handed weapon, so it has no off hand.")
        return
    end
    ClearCursor()   -- puts the item back where it came from
    SetSlot(i, which, itemID)
end

local function MakeWeaponSlot(box, i, which)
    local slot = CreateFrame("Button", nil, box)
    slot:SetSize(SLOT_SIZE, SLOT_SIZE)
    slot.icon = slot:CreateTexture(nil, "ARTWORK")
    slot.icon:SetAllPoints()
    slot:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")

    slot:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    slot:SetScript("OnReceiveDrag", function() DropOnSlot(i, which) end)
    slot:SetScript("OnClick", function(_, button)
        if button == "RightButton" then
            SetSlot(i, which, nil)
        else
            DropOnSlot(i, which)   -- clicking while holding an item also drops it
        end
    end)
    slot:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        local set = db and GetSets()[i]
        local id = set and set[which]
        local heading = "Set " .. i .. ": " .. SLOT_LABEL[which]
        if id then
            GameTooltip:SetItemByID(id)
            GameTooltip:AddLine(heading .. " - right-click to clear", 0.6, 0.6, 0.6)
        elseif which == "off" and set and IsTwoHander(set.main) then
            GameTooltip:SetText(heading)
            GameTooltip:AddLine("Not used with a two-handed weapon", 0.6, 0.6, 0.6)
        else
            GameTooltip:SetText(heading)
            GameTooltip:AddLine("Drag a weapon here" .. (which == "off" and " (optional)" or ""), 0.6, 0.6, 0.6)
        end
        GameTooltip:Show()
    end)
    slot:SetScript("OnLeave", GameTooltip_Hide)
    return slot
end

-- Layout, centered in the window:
--           Set 1                Set 2
--          [MH][OH]   [Swap]   [MH][OH]
local SET_GAP = 4    -- space between each set and the Swap button
swapButton:SetPoint("BOTTOM", tools, "BOTTOM", 0, 32 + (BOX_PAD * 2 + SLOT_SIZE - 20) / 2)

for i = 1, 2 do
    local box = CreateFrame("Frame", nil, tools, "BackdropTemplate")
    box:SetSize(BOX_PAD * 2 + SLOT_SIZE * 2 + 2, BOX_PAD * 2 + SLOT_SIZE)
    box:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 2 })
    if i == 1 then
        box:SetPoint("RIGHT", swapButton, "LEFT", -SET_GAP, 0)
    else
        box:SetPoint("LEFT", swapButton, "RIGHT", SET_GAP, 0)
    end

    box.label = box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    box.label:SetPoint("BOTTOM", box, "TOP", 0, 2)
    box.label:SetText("Set " .. i)

    box.main = MakeWeaponSlot(box, i, "main")
    box.main:SetPoint("LEFT", box, "LEFT", BOX_PAD, 0)
    box.off = MakeWeaponSlot(box, i, "off")
    box.off:SetPoint("LEFT", box.main, "RIGHT", 2, 0)

    setBoxes[i] = box
end


-- Fills and lays out the player rows; returns how far right the table reaches
local function LayoutTable(names, classes)
    -- Fill one row per player and measure each column
    local wName = headName:GetStringWidth()
    local wGold = headGold:GetStringWidth()
    local wSlot = headSlot:GetStringWidth()
    local wSpan = 0
    for i, name in ipairs(names) do
        local r = GetRow(i)
        local n, g, s, span = FormatCells(name, classes[name])
        r.name:SetText(n)
        r.name:Show()
        wName = math.max(wName, r.name:GetStringWidth())
        if span then
            -- One label across Gold + Slots instead of two cells
            r.gold:Hide(); r.slot:Hide()
            r.span:SetText(span); r.span:Show()
            wSpan = math.max(wSpan, r.span:GetStringWidth())
        else
            r.span:Hide()
            r.gold:SetText(g); r.gold:Show()
            r.slot:SetText(s); r.slot:Show()
            wGold = math.max(wGold, r.gold:GetStringWidth())
            wSlot = math.max(wSlot, r.slot:GetStringWidth())
        end
    end
    for i = #names + 1, #rows do   -- hide rows left over from a bigger group
        local r = rows[i]
        r.name:Hide(); r.gold:Hide(); r.slot:Hide(); r.span:Hide()
    end

    -- Lay out columns: Name left-aligned, Gold and Slots right-aligned to their column edge
    local goldLeft = wName + COL_GAP
    local goldRight = goldLeft + wGold
    local slotRight = goldRight + COL_GAP + wSlot
    headGold:ClearAllPoints(); headGold:SetPoint("TOPRIGHT", headName, "TOPLEFT", goldRight, 0)
    headSlot:ClearAllPoints(); headSlot:SetPoint("TOPRIGHT", headName, "TOPLEFT", slotRight, 0)
    for i = 1, #names do
        local r = rows[i]
        r.gold:ClearAllPoints(); r.gold:SetPoint("TOPRIGHT", r.name, "TOPLEFT", goldRight, 0)
        r.slot:ClearAllPoints(); r.slot:SetPoint("TOPRIGHT", r.name, "TOPLEFT", slotRight, 0)
        -- Starts at the left edge of the Gold column and runs on into Slots as far as it needs
        r.span:ClearAllPoints()
        r.span:SetPoint("TOPLEFT", r.name, "TOPLEFT", goldLeft, 0)
    end
    local tableRight = math.max(slotRight, goldLeft + wSpan)   -- only matters if the label outruns Slots
    return tableRight
end

local function Refresh()
    if not db then return end
    local inCombat = InCombatLockdown()
    if db.shown == false then
        if not inCombat then frame:Hide() end
        return
    end

    local names, classes = GetRosterNames()
    local now, newcomer = GetTime(), false
    for _, name in ipairs(names) do
        if not firstSeen[name] then
            firstSeen[name] = now
            newcomer = true
        end
    end
    if newcomer then
        -- Re-check once the grace period is over, so "no addon" appears without waiting for another event
        C_Timer.After(NO_ADDON_WAIT + 0.5, Refresh)
    end
    -- Group table (collapsible). Nothing in it is secure, but the window can't resize in combat,
    -- so it's only opened/closed out of combat (see SetGroupOpen).
    local groupOpen = db.groupOpen ~= false
    headName:SetShown(groupOpen); headGold:SetShown(groupOpen); headSlot:SetShown(groupOpen)
    headLine:SetShown(groupOpen)
    local tableRight, tableH = 0, 0
    if groupOpen then
        tableRight = LayoutTable(names, classes)
        tableH = 5 + headName:GetStringHeight() + 3 + #names * ROW_H
    else
        for _, r in ipairs(rows) do
            r.name:Hide(); r.gold:Hide(); r.slot:Hide(); r.span:Hide()
        end
    end

    -- Resizing/showing is skipped in combat (the secure button inside the window restricts it);
    -- the next refresh after combat catches up.
    if not inCombat then
        groupToggle:SetOpen(groupOpen)
        local open = db.toolsOpen == true
        tools:SetShown(open)
        toolsToggle:SetOpen(open)
        local toggleBottom = open and ROW_AREA or 4
        toolsToggle:ClearAllPoints()
        toolsToggle:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 6, toggleBottom)

        local height = 7 + title:GetStringHeight() + tableH + 6 + TOGGLE_H + toggleBottom
        frame:SetHeight(height)
        frame:SetWidth(math.max(MIN_WIDTH, 8 + tableRight + 10))
        frame:Show()
    end
end

-- Returns false (and says why) if it can't change right now
local function SetToolsOpen(open)
    if not db then return false end
    if InCombatLockdown() then
        print("VrashPartySlots: the weapon swap & target section can't be opened or closed during combat.")
        return false
    end
    db.toolsOpen = open
    Refresh()
    return true
end

toolsToggle:SetScript("OnClick", function()
    if db then SetToolsOpen(not db.toolsOpen) end
end)

local function SetGroupOpen(open)
    if not db then return false end
    if InCombatLockdown() then
        print("VrashPartySlots: the group table can't be opened or closed during combat.")
        return false
    end
    db.groupOpen = open
    Refresh()
    return true
end

groupToggle:SetScript("OnClick", function()
    if db then SetGroupOpen(db.groupOpen == false) end
end)

---------------------------------------------------------------------
-- Messaging
---------------------------------------------------------------------
local function Broadcast()
    local channel = GetChannel()
    if not channel then return end
    if UnitAffectingCombat("player") then
        pending = true            -- send once combat ends
        return
    end
    pending = false
    -- Sending slots alone (no ":gold") is the older message format, so every version understands it
    local msg = Setting("shareGold") and (CountFree() .. ":" .. MyGold()) or tostring(CountFree())
    C_ChatInfo.SendAddonMessage(PREFIX, msg, channel)
end

local function QueueUpdate(delay)
    local due = GetTime() + delay
    if pendingTimer then
        if pendingTimer.due <= due then return end   -- an earlier send is already scheduled
        pendingTimer.handle:Cancel()
    end
    local t = { due = due }
    t.handle = C_Timer.NewTimer(delay, function()
        pendingTimer = nil
        Broadcast()
        Refresh()
    end)
    pendingTimer = t
end

local function PruneOthers()
    local inGroup = {}
    for _, name in ipairs(GetRosterNames()) do inGroup[name] = true end
    for name in pairs(others) do
        if not inGroup[name] then others[name] = nil end
    end
    for name in pairs(firstSeen) do
        if not inGroup[name] then firstSeen[name] = nil end   -- rejoining restarts the grace period
    end
end

---------------------------------------------------------------------
-- Addon-message sniffer (/vrashslots sniff): records every addon message prefix we receive,
-- with counts and a few sample messages, so we can see what other addons send.
-- Note: the game only delivers messages for prefixes some installed addon has registered,
-- so this shows traffic for addons *you* run, plus the extra prefixes listed below.
-- Saved in db.sniff, so it survives /reload and can be read from the SavedVariables file.
---------------------------------------------------------------------
local SNIFF_MAX_PREFIXES = 200
local SNIFF_MAX_SAMPLES = 3
local SNIFF_SAMPLE_LEN = 200

-- Other addons' prefixes to listen for while sniffing, so their traffic shows up even if
-- you don't have them installed (the game only delivers prefixes someone registered).
-- Looked up in their source:
--   DBM "D5", BigWigs "BigWigs", Details "DTLS",
--   RCLootCouncil "RCLC" (main), "RCLCv" (version checks), "RCLCs" (sync)
local SNIFF_EXTRA_PREFIXES = { "D5", "BigWigs", "DTLS", "RCLC", "RCLCv", "RCLCs" }

local function SniffListen()
    for _, p in ipairs(SNIFF_EXTRA_PREFIXES) do
        C_ChatInfo.RegisterAddonMessagePrefix(p)
    end
end

local function SniffRecord(prefix, msg, channel, sender)
    db.sniff = db.sniff or { count = 0, prefixes = {} }
    local s = db.sniff
    local p = s.prefixes[prefix]
    if not p then
        if s.count >= SNIFF_MAX_PREFIXES then return end
        p = { count = 0, channels = {}, senders = {}, samples = {} }
        s.prefixes[prefix] = p
        s.count = s.count + 1
    end
    p.count = p.count + 1
    p.channels[channel or "?"] = true
    p.senders[ShortName(sender) or "?"] = true
    if #p.samples < SNIFF_MAX_SAMPLES then
        local sample = (msg or ""):sub(1, SNIFF_SAMPLE_LEN)
        for _, existing in ipairs(p.samples) do
            if existing == sample then return end
        end
        p.samples[#p.samples + 1] = sample
    end
end

local function ChatSafe(s)
    -- Make raw message text printable: control bytes -> ".", and escape "|" so it isn't read as a color code
    return (s:gsub("%c", "."):gsub("|", "||"))
end

local function KeysJoined(t)
    local list = {}
    for k in pairs(t) do list[#list + 1] = k end
    table.sort(list)
    return table.concat(list, ", ")
end

local function SniffReport()
    local s = db.sniff
    if not s or s.count == 0 then
        print("VrashPartySlots sniff: nothing recorded yet.")
        return
    end
    local list = {}
    for prefix, p in pairs(s.prefixes) do list[#list + 1] = { prefix = prefix, p = p } end
    table.sort(list, function(a, b) return a.p.count > b.p.count end)
    print(string.format("VrashPartySlots sniff: %d prefixes%s", #list, db.sniffing and " (still recording)" or ""))
    for _, e in ipairs(list) do
        local p = e.p
        print(string.format("|cffffd100%s|r  x%d  [%s]  from: %s",
            e.prefix, p.count, KeysJoined(p.channels), KeysJoined(p.senders)))
        for _, sample in ipairs(p.samples) do
            print("    " .. ChatSafe(sample:sub(1, 120)))
        end
    end
end

---------------------------------------------------------------------
-- Events
---------------------------------------------------------------------
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("BAG_UPDATE_DELAYED")
events:RegisterEvent("PLAYER_MONEY")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("CHAT_MSG_ADDON")
pcall(events.RegisterEvent, events, "CHAT_MSG_ADDON_LOGGED")   -- logged-channel addon messages; sniff only (pcall: may not exist on every client)
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
events:RegisterEvent("GET_ITEM_INFO_RECEIVED")   -- item names load late; refresh the swap macros

events:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        local addonName = ...
        if addonName ~= "VrashPartySlots" then return end
        VrashPartySlotsDB = VrashPartySlotsDB or {}
        db = VrashPartySlotsDB
        if db.pos then
            frame:ClearAllPoints()
            frame:SetPoint(db.pos[1], UIParent, db.pos[2], db.pos[3], db.pos[4])
        end

    elseif event == "PLAYER_ENTERING_WORLD" then
        C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
        if db and db.sniffing then SniffListen() end   -- recording carries across /reload
        QueueUpdate(GROUP_DELAY)
        -- Ask the group to re-send their counts (after a /reload nobody else would know to)
        C_Timer.After(GROUP_DELAY, function()
            local channel = GetChannel()
            if channel then C_ChatInfo.SendAddonMessage(PREFIX, "REQ", channel) end
        end)
        UpdateWeaponSlots()
        SyncSwap()

    elseif event == "GET_ITEM_INFO_RECEIVED" then
        SyncSwap()

    elseif event == "PLAYER_EQUIPMENT_CHANGED" then
        UpdateWeaponSlots()   -- glow updates even in combat
        SyncSwap()            -- no-op in combat; the secure snippet handles flipping there

    elseif event == "GROUP_ROSTER_UPDATE" then
        PruneOthers()
        QueueUpdate(GROUP_DELAY)   -- everyone re-broadcasts, so newcomers learn all counts

    elseif event == "BAG_UPDATE_DELAYED" or event == "PLAYER_MONEY" then
        QueueUpdate(BAG_DELAY)

    elseif event == "PLAYER_REGEN_ENABLED" then
        SyncMacro()
        SyncSwap()
        Refresh()
        if pending then QueueUpdate(GROUP_DELAY) end

    elseif event == "CHAT_MSG_ADDON" or event == "CHAT_MSG_ADDON_LOGGED" then
        local prefix, msg, channel, sender = ...
        if db and db.sniffing then SniffRecord(prefix, msg, channel, sender) end
        if event ~= "CHAT_MSG_ADDON" or prefix ~= PREFIX then return end
        local name = ShortName(sender)
        if name == ShortName(GetUnitName("player", true)) then return end
        if msg == "REQ" then
            -- They (re)loaded and want everyone's counts. They clearly run the addon, too.
            others[name] = others[name] or {}
            QueueUpdate(GROUP_DELAY)
            Refresh()
            return
        end
        local free, gold = msg:match("^(%d+):(%d+)$")
        if not free then free = msg:match("^(%d+)$") end
        if free then
            others[name] = { free = tonumber(free), gold = gold and tonumber(gold) or nil }
            Refresh()
        end
    end
end)

---------------------------------------------------------------------
-- Slash command: /vrashslots (toggle), /vrashslots print,
-- /vrashslots sniff [report | clear]
---------------------------------------------------------------------
SLASH_VRASHPARTYSLOTS1 = "/vrashslots"
SLASH_VRASHPARTYSLOTS2 = "/vrashbags"   -- old name, still works
SlashCmdList["VRASHPARTYSLOTS"] = function(arg)
    if not db then return end
    arg = strtrim((arg or ""):lower())
    if arg == "sniff" then
        db.sniffing = not db.sniffing
        if db.sniffing then
            db.sniff = db.sniff or { count = 0, prefixes = {} }
            SniffListen()
            print("VrashPartySlots sniff: recording addon messages, including DBM, BigWigs, Details and RCLootCouncil (keeps going across /reload). "
                .. "Type /vrashslots sniff again to stop, or /vrashslots sniff report to see results.")
        else
            print("VrashPartySlots sniff: stopped.")
            SniffReport()
        end
    elseif arg == "sniff report" then
        SniffReport()
    elseif arg == "sniff clear" then
        db.sniff = { count = 0, prefixes = {} }
        print("VrashPartySlots sniff: cleared.")
    elseif arg == "print" then
        local names, classes = GetRosterNames()
        for _, name in ipairs(names) do
            local n, g, s, span = FormatCells(name, classes[name], true)
            if span then
                print(n .. " - " .. span)
            else
                print(string.format("%s - Gold: %s, Slots: %s", n, g, s))
            end
        end
    else
        db.shown = (db.shown == false)
        Refresh()
        print("VrashPartySlots: " .. (db.shown and "shown" or "hidden"))
    end
end

---------------------------------------------------------------------
-- Settings window: /vrash  (Esc or the X closes it)
-- "/vrash <command>" also works as a shortcut for "/vrashslots <command>".
---------------------------------------------------------------------
local settings = CreateFrame("Frame", "VrashPartySlotsSettings", UIParent, "BackdropTemplate")
settings:SetWidth(210)
settings:SetPoint("CENTER")
settings:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
settings:SetBackdropColor(0, 0, 0, 0.9)
settings:SetFrameStrata("DIALOG")
settings:SetClampedToScreen(true)
settings:SetMovable(true)
settings:EnableMouse(true)
settings:RegisterForDrag("LeftButton")
settings:SetScript("OnDragStart", settings.StartMoving)
settings:SetScript("OnDragStop", settings.StopMovingOrSizing)
settings:Hide()
tinsert(UISpecialFrames, "VrashPartySlotsSettings")   -- lets Esc close it

local sTitle = settings:CreateFontString(nil, "OVERLAY", "GameFontNormal")
sTitle:SetPoint("TOPLEFT", 10, -10)
sTitle:SetText("VrashPartySlots")

local sClose = CreateFrame("Button", nil, settings, "UIPanelCloseButton")
sClose:SetPoint("TOPRIGHT", 2, 2)

local controls = {}   -- each has :Update() to re-read its current value
local nextY = -30

local function AddCheck(label, get, set)
    local cb = CreateFrame("CheckButton", nil, settings, "UICheckButtonTemplate")
    cb:SetSize(22, 22)
    cb:SetPoint("TOPLEFT", 8, nextY)
    local text = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    text:SetText(label)
    cb:SetScript("OnClick", function(self)
        set(self:GetChecked() and true or false)
        self:SetChecked(get())   -- re-read, in case the change was refused (e.g. in combat)
    end)
    cb.Update = function() cb:SetChecked(get()) end
    controls[#controls + 1] = cb
    nextY = nextY - 22
end

-- A "label  [-] value [+]" row. lo/hi can be numbers or functions (limits that depend on other settings).
local function AddStepper(label, key, lo, hi)
    local function limit(v) return type(v) == "function" and v() or v end
    local row = CreateFrame("Frame", nil, settings)
    row:SetSize(184, 20)
    row:SetPoint("TOPLEFT", 12, nextY)
    local text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("LEFT")
    text:SetText(label)

    local plus = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    plus:SetSize(18, 18)
    plus:SetPoint("RIGHT")
    plus:SetText("+")
    local value = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    value:SetWidth(22)
    value:SetJustifyH("CENTER")
    value:SetPoint("RIGHT", plus, "LEFT", 0, 0)
    local minus = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    minus:SetSize(18, 18)
    minus:SetPoint("RIGHT", value, "LEFT", 0, 0)
    minus:SetText("-")

    local function change(delta)
        db[key] = math.min(limit(hi), math.max(limit(lo), Setting(key) + delta))
        value:SetText(Setting(key))
        Refresh()
    end
    minus:SetScript("OnClick", function() change(-1) end)
    plus:SetScript("OnClick", function() change(1) end)
    row.Update = function() value:SetText(Setting(key)) end
    controls[#controls + 1] = row
    nextY = nextY - 22
end

AddCheck("Show window",
    function() return db.shown ~= false end,
    function(v) db.shown = v; Refresh() end)
AddCheck("Lock window position",
    function() return Setting("locked") end,
    function(v) db.locked = v end)
AddCheck("Show group table",
    function() return db.groupOpen ~= false end,
    function(v) SetGroupOpen(v) end)
AddCheck("Show weapon swap & target",
    function() return db.toolsOpen == true end,
    function(v) SetToolsOpen(v) end)
AddCheck("Share my gold with the group",
    function() return Setting("shareGold") end,
    function(v) db.shareGold = v; QueueUpdate(GROUP_DELAY) end)   -- re-send so others update

nextY = nextY - 6
AddStepper("Orange at or below", "warnSlots", function() return Setting("critSlots") end, 40)
AddStepper("Red at or below", "critSlots", 0, function() return Setting("warnSlots") end)
AddStepper("Max name length", "nameMax", 3, 16)

local sHint = settings:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
sHint:SetPoint("TOPLEFT", 12, nextY - 6)
sHint:SetText("More: /vrashslots print, /vrashslots sniff")
settings:SetHeight(-nextY + 26)

settings:SetScript("OnShow", function()
    for _, c in ipairs(controls) do c.Update() end
end)

SLASH_VRASHSETTINGS1 = "/vrash"
SlashCmdList["VRASHSETTINGS"] = function(arg)
    if not db then return end
    arg = strtrim(arg or "")
    if arg ~= "" then
        SlashCmdList["VRASHPARTYSLOTS"](arg)
        return
    end
    settings:SetShown(not settings:IsShown())
end
