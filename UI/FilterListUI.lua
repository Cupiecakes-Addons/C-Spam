local addonName, CSPAM = ...

CSPAM.UI = {}
local UI = CSPAM.UI
local L = CSPAM.L

local mainFrame = nil
local activeTab = 1
local searchFilter = ""
local contentPanels = {}
UI.contentPanels = contentPanels
local tabButtons = {}
UI.tabButtons = tabButtons

-- =============================================================================
-- INTERCEPT LOG AGE COLUMN
-- The age column reads relative ("4m"), so it has to advance under its own
-- power: UI:Refresh() only runs on an intercept or a tab change, and an age
-- that silently freezes at "4m" for an hour is worse than no age at all.
-- The ticker repaints only the age FontStrings of the visible rows, and only
-- while the Intercept Log tab is actually on screen.
-- =============================================================================

local ageTicker = nil

local function SetRowAge(row, now)
    if not (row.age and row.entryTime) then return end
    local text, r, g, b = CSPAM.FormatAge(row.entryTime, now)
    -- The colour is a pure function of the bucket the text came from, so an
    -- unchanged string means an unchanged row; skip the SetText churn.
    if text == row.ageText then return end
    row.ageText = text
    row.age:SetText(text)
    row.age:SetTextColor(r, g, b)
end

-- Single "when did the last one land" readout in the log header bar
local function UpdateLastHit(now)
    local p3 = contentPanels[3]
    if not (p3 and p3.lastHit) then return end

    local log = CSPAM.db and CSPAM.db.filteredLog
    local newest = log and log[1]
    if not newest then
        p3.lastHit:SetText("")
        return
    end

    local text, r, g, b = CSPAM.FormatAge(newest.timestamp, now)
    if text == "now" then
        p3.lastHit:SetText("LAST INTERCEPT JUST NOW")
    else
        p3.lastHit:SetText("LAST INTERCEPT " .. text .. " AGO")
    end
    p3.lastHit:SetTextColor(r, g, b)
end

-- Running intercept tallies in the header bar. totalFiltered is persisted in
-- SavedVariables so it survives logouts (the "since install" number); the
-- session figure is in-memory only.
local function FormatCount(n)
    n = n or 0
    if BreakUpLargeNumbers then
        return BreakUpLargeNumbers(n)
    end
    return tostring(n)
end

local function UpdateStatsReadout()
    if not (mainFrame and mainFrame.statsText) then return end
    local total = (CSPAM.db and CSPAM.db.stats and CSPAM.db.stats.totalFiltered) or 0
    mainFrame.statsText:SetText(string.format(
        "|cff888888INTERCEPTED|r |cffff2020%s|r |cff888888ALL-TIME|r  |cff555555\194\183|r  |cffff2020%s|r |cff888888SESSION|r",
        FormatCount(total), FormatCount(CSPAM.sessionFiltered)))
end

local function StopAgeTicker()
    if ageTicker then
        ageTicker:Cancel()
        ageTicker = nil
    end
end

local function StartAgeTicker()
    if ageTicker then return end
    ageTicker = C_Timer.NewTicker(1, function()
        if not (mainFrame and mainFrame:IsShown() and activeTab == 3) then
            StopAgeTicker()
            return
        end

        local now = time()
        UpdateLastHit(now)

        local parent = contentPanels[3] and contentPanels[3].logContent
        if not (parent and parent.rows) then return end
        for _, row in ipairs(parent.rows) do
            if row:IsShown() then
                SetRowAge(row, now)
            end
        end
    end)
end

-- =============================================================================
-- ELVUI AESTHETIC DESIGN SYSTEM & WIDGET FACTORY
-- =============================================================================

local SOLID_TEX = "Interface\\Buttons\\WHITE8X8"

-- Dark & Semi-Transparent Palette (Directly matching ElvUI's Transparent Backdrop)
local C_BG_DARK    = { 0.05, 0.05, 0.06, 0.78 }
local C_BG_PANEL   = { 0.07, 0.07, 0.08, 0.70 }
local C_BG_ROW_ALT = { 0.06, 0.06, 0.08, 0.50 }
local C_ROW_ODD    = { 0.05, 0.05, 0.07, 0.35 }
local C_ROW_EVEN   = C_BG_ROW_ALT
local C_ROW_BORDER = { 0.12, 0.12, 0.15, 0.50 }
local C_BORDER     = { 0.00, 0.00, 0.00, 1.00 }
local C_INNER_BORD = { 0.18, 0.18, 0.22, 0.85 }
local C_ACCENT     = { 0.00, 0.70, 1.00, 1.00 } -- ElvUI Cyan
local C_ACCENT_RED = { 1.00, 0.23, 0.19, 1.00 } -- C-SPAM Red
local C_BTN_NORMAL = { 0.12, 0.12, 0.15, 0.85 }
local C_BTN_HOVER  = { 0.18, 0.18, 0.22, 0.95 }
local C_BTN_HOVER_RED = { 0.40, 0.10, 0.10, 0.90 }
local C_BORDER_ARMED = { 0.00, 0.80, 0.20, 1.00 }
local C_BORDER_DISARMED = { 0.80, 0.10, 0.10, 1.00 }

-- Apply ElvUI 1-pixel flat backdrop with outer border & transparency support
local function CreateElvBackdrop(frame, bgCol, borderCol, isTransparent)
    if frame.SetTemplate then
        frame:SetTemplate(isTransparent and "Transparent" or "Default")
    else
        frame:SetBackdrop({
            bgFile = SOLID_TEX,
            edgeFile = SOLID_TEX,
            tile = false, tileSize = 0, edgeSize = 1,
            insets = { left = 1, right = 1, top = 1, bottom = 1 }
        })
        local bg = bgCol or (isTransparent and C_BG_DARK or C_BG_PANEL)
        local bc = borderCol or C_INNER_BORD
        frame:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 0.8)
        frame:SetBackdropBorderColor(bc[1], bc[2], bc[3], bc[4] or 1)
    end
end

-- Attach Rich ElvUI Hover Tooltip
local function RenderElvTooltip(frame)
    GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()
    GameTooltip:AddLine("|cff00e5ff" .. (frame.ttTitle or "") .. "|r", 1, 1, 1)
    if frame.ttDesc then
        GameTooltip:AddLine(frame.ttDesc, 0.9, 0.9, 0.9, true)
    end
    if frame.ttExample then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("|cffffd100Example Behavior:|r", 1, 0.82, 0)
        GameTooltip:AddLine(frame.ttExample, 0.8, 0.8, 0.8, true)
    end
    GameTooltip:Show()
end

-- The tooltip text lives on the frame rather than in the handler's closure,
-- for two reasons. HookScript appends: re-pointing a tooltip the old way
-- stacked another OnEnter (and OnLeave) handler on the frame every time, so
-- the mode button accumulated one more per click for the life of the session.
-- And because the text was only assembled inside OnEnter, clicking a button
-- already under the cursor left the visible tooltip showing the previous
-- mode until you moved the mouse away and back. Hooking once and repainting
-- in place when this frame already owns the tooltip fixes both.
local function SetElvTooltip(frame, title, desc, example)
    frame.ttTitle, frame.ttDesc, frame.ttExample = title, desc, example

    if not frame.ttHooked then
        frame.ttHooked = true
        frame:HookScript("OnEnter", RenderElvTooltip)
        frame:HookScript("OnLeave", function() GameTooltip:Hide() end)
    elseif GameTooltip:IsShown() and GameTooltip:GetOwner() == frame then
        RenderElvTooltip(frame)
    end
end

-- ElvUI Flat Button
local function CreateElvButton(parent, text, width, height, isRed)
    local btn = CreateFrame("Button", nil, parent, "BackdropTemplate")
    btn:SetSize(width or 100, height or 22)
    CreateElvBackdrop(btn, C_BTN_NORMAL, C_INNER_BORD, false)

    btn.text = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    btn.text:SetPoint("CENTER", 0, 0)
    btn.text:SetText(text or "")

    btn:SetScript("OnEnter", function(self)
        if not self:IsEnabled() then return end
        local hoverCol = isRed and C_BTN_HOVER_RED or C_BTN_HOVER
        local borderCol = isRed and C_ACCENT_RED or C_ACCENT
        self:SetBackdropColor(hoverCol[1], hoverCol[2], hoverCol[3], hoverCol[4])
        self:SetBackdropBorderColor(borderCol[1], borderCol[2], borderCol[3], borderCol[4])
    end)

    btn:SetScript("OnLeave", function(self)
        local restBorder = self.restBorderCol or C_INNER_BORD
        self:SetBackdropColor(C_BTN_NORMAL[1], C_BTN_NORMAL[2], C_BTN_NORMAL[3], C_BTN_NORMAL[4])
        self:SetBackdropBorderColor(restBorder[1], restBorder[2], restBorder[3], restBorder[4])
    end)

    function btn:SetText(newText)
        self.text:SetText(newText)
    end

    return btn
end

-- ElvUI Flat Toggle (checkbox/radio) with label and properly bounded subtext.
-- opts: { radio, size, inset, accent, label, subText, onClick, textWidth }
local function CreateElvToggle(parent, opts)
    local size = opts.size or 16
    local inset = opts.inset or 3
    local accent = opts.accent or C_ACCENT

    local toggle = CreateFrame("Button", nil, parent, "BackdropTemplate")
    toggle:SetSize(size, size)
    CreateElvBackdrop(toggle, C_BTN_NORMAL, C_INNER_BORD, false)

    local inner = toggle:CreateTexture(nil, "OVERLAY")
    inner:SetTexture(SOLID_TEX)
    inner:SetPoint("TOPLEFT", inset, -inset)
    inner:SetPoint("BOTTOMRIGHT", -inset, inset)
    inner:SetColorTexture(accent[1], accent[2], accent[3], 1)
    inner:Hide()
    toggle.inner = inner

    toggle.text = toggle:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    toggle.text:SetPoint("LEFT", toggle, "RIGHT", 7, 0)
    toggle.text:SetText(opts.label or "")

    if opts.subText then
        local sub = parent:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        sub:SetPoint("TOPLEFT", toggle, "BOTTOMLEFT", size + 7, -2)
        local maxW = opts.textWidth or (parent:GetWidth() > 50 and (parent:GetWidth() - 44) or 285)
        sub:SetWidth(maxW)
        sub:SetWordWrap(true)
        sub:SetJustifyH("LEFT")
        sub:SetText(opts.subText)
        toggle.sub = sub
    end

    local checked = false
    function toggle:SetChecked(val)
        checked = (val == true)
        if checked then
            inner:Show()
            self:SetBackdropBorderColor(accent[1], accent[2], accent[3], 1)
        else
            inner:Hide()
            self:SetBackdropBorderColor(C_INNER_BORD[1], C_INNER_BORD[2], C_INNER_BORD[3], 1)
        end
    end

    function toggle:GetChecked()
        return checked
    end

    toggle:SetScript("OnClick", function(self)
        if opts.radio then
            -- Radio selection state is driven by the group owner via SetChecked
            if opts.onClick then opts.onClick() end
        else
            self:SetChecked(not checked)
            if opts.onClick then opts.onClick(checked) end
        end
    end)

    toggle:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(accent[1], accent[2], accent[3], 1)
    end)

    toggle:SetScript("OnLeave", function(self)
        if not checked then
            self:SetBackdropBorderColor(C_INNER_BORD[1], C_INNER_BORD[2], C_INNER_BORD[3], 1)
        end
    end)

    return toggle
end

local function CreateElvCheckBox(parent, labelText, subText, onClick, textWidth)
    return CreateElvToggle(parent, {
        label = labelText,
        subText = subText,
        onClick = onClick,
        textWidth = textWidth,
    })
end

local function CreateElvRadio(parent, labelText, subText, onClick, textWidth)
    return CreateElvToggle(parent, {
        radio = true,
        size = 14,
        inset = 2,
        accent = C_ACCENT_RED,
        label = labelText,
        subText = subText,
        onClick = onClick,
        textWidth = textWidth,
    })
end

-- ElvUI Flat EditBox
local function CreateElvEditBox(parent, width, height)
    local eb = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
    eb:SetSize(width or 180, height or 22)
    CreateElvBackdrop(eb, { 0.05, 0.05, 0.07, 0.75 }, C_INNER_BORD, false)
    eb:SetFontObject("GameFontHighlightSmall")
    eb:SetTextInsets(6, 6, 2, 2)
    eb:SetAutoFocus(false)

    eb:SetScript("OnEditFocusGained", function(self)
        self:SetBackdropBorderColor(C_ACCENT[1], C_ACCENT[2], C_ACCENT[3], 1)
    end)

    eb:SetScript("OnEditFocusLost", function(self)
        self:SetBackdropBorderColor(C_INNER_BORD[1], C_INNER_BORD[2], C_INNER_BORD[3], 1)
    end)

    eb:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)

    return eb
end

-- ElvUI Section Card Frame
local function CreateElvCard(parent, titleText, descText, width, height)
    local card = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    card:SetSize(width, height)
    CreateElvBackdrop(card, { 0.06, 0.06, 0.08, 0.65 }, C_INNER_BORD, true)

    if titleText then
        local header = card:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        header:SetPoint("TOPLEFT", 10, -8)
        header:SetText("|cff00e5ff" .. titleText .. "|r")
        card.header = header
    end

    if descText then
        local desc = card:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        desc:SetPoint("TOPLEFT", 10, -24)
        desc:SetWidth(width - 20)
        desc:SetWordWrap(true)
        desc:SetJustifyH("LEFT")
        desc:SetText(descText)
        card.desc = desc
    end

    return card
end

-- =============================================================================
-- MAIN CONSOLE INITIALIZATION
-- =============================================================================

function UI:Init()
    if mainFrame then return end

    mainFrame = CreateFrame("Frame", "CSPAMMainFrame", UIParent, "BackdropTemplate")
    UI.mainFrame = mainFrame
    mainFrame:SetSize(720, 580)
    local pos = CSPAM.db and CSPAM.db.windowPosition
    if pos and pos.point and pos.x and pos.y then
        mainFrame:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x, pos.y)
    else
        mainFrame:SetPoint("CENTER")
    end
    mainFrame:SetMovable(true)
    mainFrame:EnableMouse(true)
    mainFrame:RegisterForDrag("LeftButton")
    mainFrame:SetScript("OnDragStart", function(self)
        self:StartMoving()
    end)
    mainFrame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relPoint, x, y = self:GetPoint()
        if point and CSPAM.db then
            CSPAM.db.windowPosition = { point = point, relPoint = relPoint, x = x, y = y }
        end
    end)
    mainFrame:SetScript("OnHide", function(self)
        self:StopMovingOrSizing()
        StopAgeTicker()
        if contentPanels[2] and contentPanels[2].HideDetail then
            contentPanels[2].HideDetail()
        end
    end)
    -- UI:Toggle() reopens straight into the last active tab without going
    -- through ShowTab, so the ticker has to be revived here too
    mainFrame:SetScript("OnShow", function()
        if activeTab == 3 then StartAgeTicker() end
    end)
    mainFrame:SetFrameStrata("MEDIUM")
    if mainFrame.SetToplevel then
        mainFrame:SetToplevel(true)
    end
    mainFrame:SetClampedToScreen(true)
    CreateElvBackdrop(mainFrame, C_BG_DARK, { 0, 0, 0, 1 }, true)
    tinsert(UISpecialFrames, "CSPAMMainFrame")

    -- Top Header Bar
    local headerBar = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
    mainFrame.headerBar = headerBar
    headerBar:SetPoint("TOPLEFT", 1, -1)
    headerBar:SetPoint("TOPRIGHT", -1, -1)
    headerBar:SetHeight(28)
    CreateElvBackdrop(headerBar, { 0.08, 0.08, 0.10, 0.80 }, C_INNER_BORD, true)
    headerBar:EnableMouse(true)
    headerBar:RegisterForDrag("LeftButton")
    headerBar:SetScript("OnDragStart", function()
        mainFrame:StartMoving()
    end)
    headerBar:SetScript("OnDragStop", function()
        mainFrame:StopMovingOrSizing()
        local point, _, relPoint, x, y = mainFrame:GetPoint()
        if point and CSPAM.db then
            CSPAM.db.windowPosition = { point = point, relPoint = relPoint, x = x, y = y }
        end
    end)

    local iconLogo = headerBar:CreateTexture(nil, "OVERLAY")
    iconLogo:SetSize(20, 20)
    iconLogo:SetPoint("LEFT", 6, 0)
    iconLogo:SetTexture("Interface\\AddOns\\" .. addonName .. "\\Media\\icon.tga")

    local title = headerBar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("LEFT", iconLogo, "RIGHT", 7, 0)
    title:SetText("|cffff3b30C-SPAM|r |cffffffffPhalanx Defense Console|r")

    local ver = headerBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    ver:SetPoint("LEFT", title, "RIGHT", 8, 0)
    ver:SetText("|cff888888v" .. CSPAM.Version .. "|r")

    local closeBtn = CreateFrame("Button", nil, headerBar, "BackdropTemplate")
    closeBtn:SetSize(20, 20)
    closeBtn:SetPoint("RIGHT", -4, 0)
    CreateElvBackdrop(closeBtn, C_BTN_NORMAL, C_INNER_BORD, false)

    local closeText = closeBtn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    closeText:SetPoint("CENTER", 0, 0)
    closeText:SetText("|cffff2020×|r")

    closeBtn:SetScript("OnClick", function() mainFrame:Hide() end)
    closeBtn:SetScript("OnEnter", function(self)
        self:SetBackdropColor(0.4, 0.1, 0.1, 1)
        self:SetBackdropBorderColor(1, 0.2, 0.2, 1)
    end)
    closeBtn:SetScript("OnLeave", function(self)
        self:SetBackdropColor(C_BTN_NORMAL[1], C_BTN_NORMAL[2], C_BTN_NORMAL[3], C_BTN_NORMAL[4])
        self:SetBackdropBorderColor(C_INNER_BORD[1], C_INNER_BORD[2], C_INNER_BORD[3], 1)
    end)

    -- Master ARM / DISARM Button
    local masterBtn = CreateElvButton(headerBar, "ARMED", 90, 20)
    masterBtn:SetPoint("RIGHT", closeBtn, "LEFT", -6, 0)
    masterBtn:SetScript("OnClick", function()
        CSPAM:ToggleEnabled()
    end)
    SetElvTooltip(masterBtn, "Master Interceptor Switch", 
        "Globally arms or disarms all chat threat filtering across all channels.\n\n" ..
        "• |cff00ff00ARMED|r: Actively scans, intercepts, and removes matching chat threats.\n" ..
        "• |cffff2020DISARMED|r: Interceptor is in standby; chat passes through unaltered.")
    mainFrame.masterBtn = masterBtn

    local statsText = headerBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    statsText:SetPoint("RIGHT", masterBtn, "LEFT", -12, 0)
    statsText:SetPoint("LEFT", ver, "RIGHT", 12, 0)
    statsText:SetJustifyH("RIGHT")
    statsText:SetWordWrap(false)
    mainFrame.statsText = statsText

    -- Tabs Container
    local tabNames = {
        L["TAB_CUSTOM"] or "Threat Matrix",
        L["TAB_PACKS"] or "Defense Packs",
        L["TAB_LOG"] or "Intercept Log",
        L["TAB_SETTINGS"] or "Radar & Config",
        L["TAB_IMPORT_EXPORT"] or "Import / Export"
    }

    local function ShowTab(tabIndex)
        activeTab = tabIndex
        for i, panel in ipairs(contentPanels) do
            if i == tabIndex then
                panel:Show()
                if tabButtons[i] then
                    tabButtons[i]:SetBackdropColor(C_BG_PANEL[1], C_BG_PANEL[2], C_BG_PANEL[3], 0.90)
                    tabButtons[i]:SetBackdropBorderColor(C_ACCENT[1], C_ACCENT[2], C_ACCENT[3], 1)
                    tabButtons[i].text:SetTextColor(C_ACCENT[1], C_ACCENT[2], C_ACCENT[3], 1)
                end
            else
                panel:Hide()
                if tabButtons[i] then
                    tabButtons[i]:SetBackdropColor(C_BTN_NORMAL[1], C_BTN_NORMAL[2], C_BTN_NORMAL[3], 0.65)
                    tabButtons[i]:SetBackdropBorderColor(C_INNER_BORD[1], C_INNER_BORD[2], C_INNER_BORD[3], 1)
                    tabButtons[i].text:SetTextColor(0.7, 0.7, 0.7, 1)
                end
            end
        end
        if tabIndex == 3 then
            StartAgeTicker()
        else
            StopAgeTicker()
        end
        if contentPanels[2] and contentPanels[2].HideDetail then
            contentPanels[2].HideDetail()
        end
        UI:Refresh()
    end

    local tabX = 8
    for i, name in ipairs(tabNames) do
        local tab = CreateFrame("Button", nil, mainFrame, "BackdropTemplate")
        tab:SetSize(136, 24)
        tab:SetPoint("TOPLEFT", tabX, -33)
        CreateElvBackdrop(tab, C_BTN_NORMAL, C_INNER_BORD, false)

        tab.text = tab:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        tab.text:SetPoint("CENTER", 0, 0)
        tab.text:SetText(name)

        tab:SetScript("OnClick", function() ShowTab(i) end)
        tab:SetScript("OnEnter", function(self)
            if activeTab ~= i then
                self:SetBackdropBorderColor(C_ACCENT[1], C_ACCENT[2], C_ACCENT[3], 0.7)
                self.text:SetTextColor(1, 1, 1, 1)
            end
        end)
        tab:SetScript("OnLeave", function(self)
            if activeTab ~= i then
                self:SetBackdropBorderColor(C_INNER_BORD[1], C_INNER_BORD[2], C_INNER_BORD[3], 1)
                self.text:SetTextColor(0.7, 0.7, 0.7, 1)
            end
        end)

        tabButtons[i] = tab
        tabX = tabX + 140

        local panel = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
        panel:SetPoint("TOPLEFT", 8, -60)
        panel:SetPoint("BOTTOMRIGHT", -8, 8)
        CreateElvBackdrop(panel, C_BG_PANEL, C_INNER_BORD, true)
        panel:Hide()
        contentPanels[i] = panel
    end

    -- =========================================================================
    -- TAB 1: THREAT MATRIX
    -- =========================================================================
    local p1 = contentPanels[1]

    local addInput = CreateElvEditBox(p1, 210, 24)
    addInput:SetPoint("TOPLEFT", 10, -10)
    local addPlaceholder = addInput:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    addPlaceholder:SetPoint("LEFT", 8, 0)
    addPlaceholder:SetText("Enter target signature / keyword...")
    addInput.placeholder = addPlaceholder
    addInput:SetScript("OnTextChanged", function(self)
        if self:GetText() == "" then addPlaceholder:Show() else addPlaceholder:Hide() end
    end)
    SetElvTooltip(addInput, "Target Signature Input", "Type the word, phrase, or pattern you wish to intercept.")

    local selectedMode = "EXACT"
    local modes = { "EXACT", "CONTAINS", "PHRASE", "REGEX" }
    local modeIndex = 1
    local modeBtn = CreateElvButton(p1, "Mode: Exact", 116, 24)
    modeBtn:SetPoint("LEFT", addInput, "RIGHT", 6, 0)
    
    local function UpdateModeTooltip()
        if selectedMode == "EXACT" then
            SetElvTooltip(modeBtn, "Mode: Exact Word (Recommended for single words)",
                "Matches isolated, standalone words only. Punctuation (like '!?,.') is automatically stripped.\n\n" ..
                "• Prevents false positives inside longer words.",
                "Blocking 'trump' intercepts 'Vote for trump!' but will NOT block 'strumpet' or 'trumpet'.")
        elseif selectedMode == "CONTAINS" then
            SetElvTooltip(modeBtn, "Mode: Contains (Substring Match)",
                "Matches the signature anywhere within the text, even when embedded inside other words.",
                "Blocking 'sell' intercepts 'reseller', 'selling', 'wholesale', etc.")
        elseif selectedMode == "PHRASE" then
            SetElvTooltip(modeBtn, "Mode: Phrase (Multi-Word Sequence)",
                "Matches multi-word phrases with normalized spacing and punctuation between words.",
                "Blocking 'project 2025' intercepts 'project   2025', 'project-2025', and 'Project 2025!'.")
        elseif selectedMode == "REGEX" then
            SetElvTooltip(modeBtn, "Mode: Regex / Lua Pattern (Advanced)",
                "Evaluates the target as an advanced Lua regular expression pattern.",
                "Example: '^wts%s+.*boost' matches any line starting with 'wts' followed by 'boost'.")
        end
    end
    UpdateModeTooltip()

    modeBtn:SetScript("OnClick", function(self)
        modeIndex = (modeIndex % #modes) + 1
        selectedMode = modes[modeIndex]
        self:SetText("Mode: " .. selectedMode:sub(1,1) .. selectedMode:sub(2):lower())
        UpdateModeTooltip()
    end)

    local addBtn = CreateElvButton(p1, "+ Register Threat", 126, 24)
    addBtn:SetPoint("LEFT", modeBtn, "RIGHT", 6, 0)
    local function SubmitCustomRule()
        if CSPAM:AddCustomRule(addInput:GetText(), selectedMode) then
            addInput:SetText("")
        end
    end
    addBtn:SetScript("OnClick", SubmitCustomRule)
    addInput:SetScript("OnEnterPressed", function(self)
        SubmitCustomRule()
        self:ClearFocus()
    end)

    local searchBox = CreateElvEditBox(p1, 160, 24)
    searchBox:SetPoint("TOPRIGHT", -10, -10)
    local sPlaceholder = searchBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    sPlaceholder:SetPoint("LEFT", 8, 0)
    sPlaceholder:SetText("Search signatures...")
    searchBox:SetScript("OnTextChanged", function(self)
        if self:GetText() == "" then sPlaceholder:Show() else sPlaceholder:Hide() end
        searchFilter = self:GetText():lower():trim()
        UI:Refresh()
    end)
    SetElvTooltip(searchBox, "Filter Matrix", "Type here to quickly filter through your registered threat signatures.")

    -- Table Header
    local thFrame = CreateFrame("Frame", nil, p1, "BackdropTemplate")
    thFrame:SetPoint("TOPLEFT", 10, -42)
    thFrame:SetPoint("TOPRIGHT", -10, -42)
    thFrame:SetHeight(20)
    CreateElvBackdrop(thFrame, { 0.10, 0.10, 0.13, 0.80 }, C_INNER_BORD, true)

    local th1 = thFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    th1:SetPoint("LEFT", 10, 0)
    th1:SetText("|cff00e5ffTARGET SIGNATURE|r")

    local th2 = thFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    th2:SetPoint("LEFT", 350, 0)
    th2:SetText("|cff00e5ffTRACKING MODE|r")

    local th3 = thFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    th3:SetPoint("RIGHT", -16, 0)
    th3:SetText("|cff00e5ffDELETE|r")

    local scrollFrame = CreateFrame("ScrollFrame", "CSPAMCustomScrollFrame", p1, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", 10, -64)
    scrollFrame:SetPoint("BOTTOMRIGHT", -26, 10)
    scrollFrame:EnableMouseWheel(true)
    scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local cur = self:GetVerticalScroll()
        local maxScroll = self:GetVerticalScrollRange()
        local step = 26
        if delta > 0 then
            self:SetVerticalScroll(math.max(0, cur - step))
        else
            self:SetVerticalScroll(math.min(maxScroll, cur + step))
        end
    end)

    local scrollContent = CreateFrame("Frame", nil, scrollFrame)
    scrollContent:SetSize(660, 400)
    scrollFrame:SetScrollChild(scrollContent)
    p1.scrollContent = scrollContent

    -- =========================================================================
    -- TAB 2: DEFENSE PACKS
    -- =========================================================================
    local p2 = contentPanels[2]
    p2.packCheckboxes = {}

    -- View 1: Cards Overview Frame
    local cardsView = CreateFrame("Frame", nil, p2)
    cardsView:SetAllPoints()
    p2.cardsView = cardsView

    local cardsScrollFrame = CreateFrame("ScrollFrame", "CSPAMPacksScrollFrame", cardsView, "UIPanelScrollFrameTemplate")
    cardsScrollFrame:SetPoint("TOPLEFT", 0, 0)
    cardsScrollFrame:SetPoint("BOTTOMRIGHT", -26, 0)
    cardsScrollFrame:EnableMouseWheel(true)
    cardsScrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local cur = self:GetVerticalScroll()
        local maxScroll = self:GetVerticalScrollRange()
        local step = 30
        if delta > 0 then
            self:SetVerticalScroll(math.max(0, cur - step))
        else
            self:SetVerticalScroll(math.min(maxScroll, cur + step))
        end
    end)
    p2.cardsScrollFrame = cardsScrollFrame

    local cardsScrollContent = CreateFrame("Frame", nil, cardsScrollFrame)
    cardsScrollContent:SetSize(674, 100)
    cardsScrollFrame:SetScrollChild(cardsScrollContent)
    p2.cardsScrollContent = cardsScrollContent

    -- View 2: Signatures Detail Frame
    local detailView = CreateFrame("Frame", nil, p2)
    detailView:SetAllPoints()
    detailView:Hide()
    p2.detailView = detailView

    local currentDetailPackKey = nil
    local packSearchFilter = ""

    local function HideDetail()
        detailView:Hide()
        cardsView:Show()
        currentDetailPackKey = nil
        packSearchFilter = ""
        if p2.searchBox then
            p2.searchBox:SetText("")
        end
    end
    p2.HideDetail = HideDetail

    -- Cards are built straight from Data/DefaultPacks.lua (name, description,
    -- example, order): a new pack added there appears here automatically
    local packKeys = {}
    for key in pairs(CSPAM.Packs or {}) do
        packKeys[#packKeys + 1] = key
    end
    table.sort(packKeys, function(a, b)
        local oa = CSPAM.Packs[a].order or math.huge
        local ob = CSPAM.Packs[b].order or math.huge
        if oa ~= ob then return oa < ob end
        return a < b
    end)

    local totalCardsHeight = math.max(100, #packKeys * 118 + 14)
    cardsScrollContent:SetSize(674, totalCardsHeight)

    local cardY = -10
    for _, key in ipairs(packKeys) do
        local pack = CSPAM.Packs[key]
        local packKey = key
        local title = (pack.name or key):upper()
        local card = CreateElvCard(cardsScrollContent, title, pack.description, 674, 105)
        card:SetPoint("TOPLEFT", 10, cardY)
        card:EnableMouseWheel(true)
        card:SetScript("OnMouseWheel", function(_, delta)
            local fn = cardsScrollFrame:GetScript("OnMouseWheel")
            if fn then fn(cardsScrollFrame, delta) end
        end)

        local cb = CreateElvCheckBox(card, "Active In Defense Matrix", nil, function(checked)
            CSPAM.db.packs[packKey] = checked
            CSPAM.Engine:RebuildIndex()
            UI:Refresh()
        end)
        cb:SetPoint("TOPLEFT", 12, -48)

        local wordCount = pack.words and #pack.words or 0

        -- Interactive clickable signature badge
        local badgeBtn = CreateFrame("Button", nil, card)
        badgeBtn:SetHeight(20)
        badgeBtn:SetPoint("LEFT", cb.text, "RIGHT", 10, 0)

        local badgeText = badgeBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        badgeText:SetPoint("LEFT", 0, 0)
        badgeText:SetText(string.format("(|cffffd100%d calibrated signatures|r |cff00e5ff[View List]|r)", wordCount))
        badgeBtn.text = badgeText
        badgeBtn:SetWidth(badgeText:GetStringWidth() + 10)

        badgeBtn:SetScript("OnEnter", function(self)
            self.text:SetText(string.format("(|cffffffff%d calibrated signatures|r |cffffd100[View List]|r)", wordCount))
        end)
        badgeBtn:SetScript("OnLeave", function(self)
            self.text:SetText(string.format("(|cffffd100%d calibrated signatures|r |cff00e5ff[View List]|r)", wordCount))
        end)
        SetElvTooltip(badgeBtn, title, "Click to view the complete list of calibrated signatures and tracking modes in this pack.")

        badgeBtn:SetScript("OnClick", function()
            p2.ShowDetail(packKey)
        end)

        if pack.example then
            local ex = card:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
            ex:SetPoint("TOPLEFT", 12, -74)
            ex:SetWidth(660)
            ex:SetJustifyH("LEFT")
            ex:SetText("|cff888888" .. pack.example .. "|r")
        end

        SetElvTooltip(cb, title, pack.description, pack.example)
        p2.packCheckboxes[packKey] = cb
        cardY = cardY - 118
    end

    -- Detail View Header Elements
    local backBtn = CreateElvButton(detailView, "< Back to Packs", 130, 24)
    backBtn:SetPoint("TOPLEFT", 10, -10)
    backBtn:SetScript("OnClick", HideDetail)
    SetElvTooltip(backBtn, "Return to Defense Packs", "Go back to the Defense Packs overview cards.")

    local detailSearchBox = CreateElvEditBox(detailView, 180, 24)
    detailSearchBox:SetPoint("TOPRIGHT", -10, -10)
    local dsPlaceholder = detailSearchBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    dsPlaceholder:SetPoint("LEFT", 8, 0)
    dsPlaceholder:SetText("Search signatures...")
    detailSearchBox.placeholder = dsPlaceholder
    p2.searchBox = detailSearchBox
    SetElvTooltip(detailSearchBox, "Search Signatures", "Type here to quickly filter signatures within this pack.")

    local detailTitle = detailView:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    detailTitle:SetPoint("LEFT", backBtn, "RIGHT", 12, 0)
    detailTitle:SetPoint("RIGHT", detailSearchBox, "LEFT", -10, 0)
    detailTitle:SetJustifyH("LEFT")
    detailTitle:SetWordWrap(false)
    detailView.title = detailTitle

    -- Table Header
    local dthFrame = CreateFrame("Frame", nil, detailView, "BackdropTemplate")
    dthFrame:SetPoint("TOPLEFT", 10, -42)
    dthFrame:SetPoint("TOPRIGHT", -10, -42)
    dthFrame:SetHeight(20)
    CreateElvBackdrop(dthFrame, { 0.10, 0.10, 0.13, 0.80 }, C_INNER_BORD, true)

    local dth1 = dthFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    dth1:SetPoint("LEFT", 10, 0)
    dth1:SetText("|cff00e5ffTARGET SIGNATURE / KEYWORD|r")

    local dth2 = dthFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    dth2:SetPoint("LEFT", 440, 0)
    dth2:SetText("|cff00e5ffTRACKING MODE|r")

    -- ScrollFrame
    local detailScrollFrame = CreateFrame("ScrollFrame", "CSPAMPackDetailScrollFrame", detailView, "UIPanelScrollFrameTemplate")
    detailScrollFrame:SetPoint("TOPLEFT", 10, -64)
    detailScrollFrame:SetPoint("BOTTOMRIGHT", -26, 10)
    detailScrollFrame:EnableMouseWheel(true)
    detailScrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local cur = self:GetVerticalScroll()
        local maxScroll = self:GetVerticalScrollRange()
        local step = 30
        if delta > 0 then
            self:SetVerticalScroll(math.max(0, cur - step))
        else
            self:SetVerticalScroll(math.min(maxScroll, cur + step))
        end
    end)

    local detailScrollContent = CreateFrame("Frame", nil, detailScrollFrame)
    detailScrollContent:SetSize(660, 400)
    detailScrollFrame:SetScrollChild(detailScrollContent)
    detailScrollContent.rows = {}
    p2.detailScrollFrame = detailScrollFrame
    p2.detailScrollContent = detailScrollContent

    -- Virtualized viewport for pack details: even a 1,000+ signature pack only
    -- allocates the ~22 rows visible in the 438px scroll window instead of
    -- creating 1,000+ permanent BackdropTemplate frames in a single frame stall.
    local DETAIL_ROW_STEP = 23
    local DETAIL_POOL_SIZE = 22
    local filteredWords = {}
    p2.filteredWords = filteredWords

    local function EnsureDetailRow(slot)
        local row = detailScrollContent.rows[slot]
        if row then return row end

        row = CreateFrame("Frame", nil, detailScrollContent, "BackdropTemplate")
        row:SetSize(656, 22)
        CreateElvBackdrop(row, C_ROW_ODD, C_ROW_BORDER, false)

        row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.text:SetPoint("LEFT", 10, 0)
        row.text:SetWidth(420)
        row.text:SetJustifyH("LEFT")
        row.text:SetWordWrap(false)

        row.mode = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.mode:SetPoint("LEFT", 440, 0)

        row:SetScript("OnEnter", function(self)
            self:SetBackdropColor(C_BTN_HOVER[1], C_BTN_HOVER[2], C_BTN_HOVER[3], C_BTN_HOVER[4])
        end)
        row:SetScript("OnLeave", function(self)
            local bg = ((self.rowIndex or 1) % 2 == 1) and C_ROW_ODD or C_ROW_EVEN
            self:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
        end)
        row:EnableMouseWheel(true)
        row:SetScript("OnMouseWheel", function(_, delta)
            local fn = detailScrollFrame:GetScript("OnMouseWheel")
            if fn then fn(detailScrollFrame, delta) end
        end)

        detailScrollContent.rows[slot] = row
        return row
    end

    local function RenderDetailViewport(scrollOffset)
        local total = #filteredWords
        local offset = scrollOffset or detailScrollFrame:GetVerticalScroll() or 0
        if offset < 0 then offset = 0 end
        local firstIdx = math.floor(offset / DETAIL_ROW_STEP) + 1
        local maxFirst = math.max(1, total - DETAIL_POOL_SIZE + 1)
        if firstIdx > maxFirst then firstIdx = maxFirst end

        for slot = 1, DETAIL_POOL_SIZE do
            local idx = firstIdx + slot - 1
            local item = filteredWords[idx]
            if item then
                local row = EnsureDetailRow(slot)
                row.rowIndex = idx
                local bg = (idx % 2 == 1) and C_ROW_ODD or C_ROW_EVEN
                row:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])

                row.text:SetText(item.text or "")

                local mode = item.mode or "EXACT"
                local modeCol = "|cff00e5ff" -- EXACT: cyan
                if mode == "PHRASE" then
                    modeCol = "|cffffd100" -- PHRASE: gold
                elseif mode == "CONTAINS" then
                    modeCol = "|cffc084fc" -- CONTAINS: purple
                elseif mode == "REGEX" then
                    modeCol = "|cff4ade80" -- REGEX: green
                end
                row.mode:SetText(modeCol .. mode .. "|r")

                row:ClearAllPoints()
                row:SetPoint("TOPLEFT", 0, -((idx - 1) * DETAIL_ROW_STEP))
                row:Show()
            elseif detailScrollContent.rows[slot] then
                detailScrollContent.rows[slot]:Hide()
            end
        end
    end
    p2.RenderDetailViewport = RenderDetailViewport

    detailScrollFrame:HookScript("OnVerticalScroll", function(_, offset)
        if detailView:IsShown() then
            RenderDetailViewport(offset)
        end
    end)

    local function RefreshDetailRows()
        if not currentDetailPackKey or not CSPAM.Packs[currentDetailPackKey] then return end
        local pack = CSPAM.Packs[currentDetailPackKey]
        local words = pack.words or {}

        table.wipe(filteredWords)
        local count = 0
        for _, item in ipairs(words) do
            local match = true
            if packSearchFilter ~= "" then
                local tMatch = item.text and item.text:lower():find(packSearchFilter, 1, true) ~= nil
                local mMatch = item.mode and item.mode:lower():find(packSearchFilter, 1, true) ~= nil
                match = tMatch or mMatch
            end
            if match then
                count = count + 1
                filteredWords[count] = item
            end
        end

        detailScrollContent:SetHeight(math.max(count * DETAIL_ROW_STEP, 380))
        if packSearchFilter == "" then
            detailTitle:SetText(string.format("|cff00e5ff%s|r  |cffffd100(%d Signatures)|r", (pack.name or currentDetailPackKey):upper(), #words))
        else
            detailTitle:SetText(string.format("|cff00e5ff%s|r  |cffffd100(%d of %d Signatures)|r", (pack.name or currentDetailPackKey):upper(), count, #words))
        end

        RenderDetailViewport(detailScrollFrame:GetVerticalScroll() or 0)
    end
    p2.RefreshDetailRows = RefreshDetailRows

    detailSearchBox:SetScript("OnTextChanged", function(self)
        local val = self:GetText():lower():trim()
        if val == "" then dsPlaceholder:Show() else dsPlaceholder:Hide() end
        packSearchFilter = val
        detailScrollFrame:SetVerticalScroll(0)
        RefreshDetailRows()
    end)

    local function ShowDetail(packKey)
        if not CSPAM.Packs[packKey] then return end
        currentDetailPackKey = packKey
        packSearchFilter = ""
        detailSearchBox:SetText("")
        dsPlaceholder:Show()

        local pack = CSPAM.Packs[packKey]
        local count = pack.words and #pack.words or 0
        detailTitle:SetText(string.format("|cff00e5ff%s|r  |cffffd100(%d Signatures)|r", (pack.name or packKey):upper(), count))

        cardsView:Hide()
        detailView:Show()
        detailScrollFrame:SetVerticalScroll(0)
        RefreshDetailRows()
    end
    p2.ShowDetail = ShowDetail

    -- =========================================================================
    -- TAB 3: INTERCEPT LOG
    -- =========================================================================
    local p3 = contentPanels[3]

    local logHeader = CreateFrame("Frame", nil, p3, "BackdropTemplate")
    logHeader:SetPoint("TOPLEFT", 10, -10)
    logHeader:SetPoint("TOPRIGHT", -10, -10)
    logHeader:SetHeight(28)
    CreateElvBackdrop(logHeader, { 0.10, 0.10, 0.13, 0.80 }, C_INNER_BORD, true)

    local logTitle = logHeader:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    logTitle:SetPoint("LEFT", 10, 0)
    logTitle:SetText("REAL-TIME THREAT INTERCEPT TELEMETRY (ROLLING 100-ENTRY LOG)")

    local purgeBtn = CreateElvButton(logHeader, "Purge Telemetry", 120, 20, true)
    purgeBtn:SetPoint("RIGHT", -4, 0)
    purgeBtn:SetScript("OnClick", function()
        table.wipe(CSPAM.db.filteredLog)
        UI:Refresh()
    end)
    SetElvTooltip(purgeBtn, "Purge Telemetry", "Clears all recorded intercept logs from addon memory.")

    local lastHit = logHeader:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    lastHit:SetPoint("RIGHT", purgeBtn, "LEFT", -12, 0)
    lastHit:SetJustifyH("RIGHT")
    p3.lastHit = lastHit

    local logScrollFrame = CreateFrame("ScrollFrame", "CSPAMLogScrollFrame", p3, "UIPanelScrollFrameTemplate")
    logScrollFrame:SetPoint("TOPLEFT", 10, -42)
    logScrollFrame:SetPoint("BOTTOMRIGHT", -26, 10)
    logScrollFrame:EnableMouseWheel(true)
    logScrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local cur = self:GetVerticalScroll()
        local maxScroll = self:GetVerticalScrollRange()
        local step = 42
        if delta > 0 then
            self:SetVerticalScroll(math.max(0, cur - step))
        else
            self:SetVerticalScroll(math.min(maxScroll, cur + step))
        end
    end)
    p3.scrollFrame = logScrollFrame

    local logContent = CreateFrame("Frame", nil, logScrollFrame)
    logContent:SetSize(660, 420)
    logScrollFrame:SetScrollChild(logContent)
    p3.logContent = logContent

    local emptyMsg = p3:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyMsg:SetPoint("CENTER", p3, "CENTER", 0, -10)
    emptyMsg:SetText("|cff666666[ RADAR ACTIVE ] Standing by for telemetry...\nIntercepted chat threats will appear here in real-time.|r")
    p3.emptyMsg = emptyMsg

    -- =========================================================================
    -- TAB 4: RADAR & CONFIG
    -- =========================================================================
    local p4 = contentPanels[4]

    -- Card 1: Engagement Doctrine (Width 338, Usable text width 280)
    local cardDoctrine = CreateElvCard(p4, "ENGAGEMENT PROTOCOL", 
        "Determines how intercepted chat messages are handled when a threat signature is triggered.", 338, 135)
    cardDoctrine:SetPoint("TOPLEFT", 10, -10)

    local rHide = CreateElvRadio(cardDoctrine, "Kinetic Intercept (Silent Drop)", 
        "Message is completely dropped. Nothing appears in your chat window.", function()
        CSPAM.db.action = "HIDE"
        CSPAM.Engine:InvalidateCache()
        p4.rHide:SetChecked(true)
        p4.rMask:SetChecked(false)
    end, 280)
    rHide:SetPoint("TOPLEFT", 12, -44)
    SetElvTooltip(rHide, "Kinetic Intercept", 
        "Silently suppresses the entire incoming chat message before it reaches your chat frame. No audio or visual notification is produced.")

    local rMask = CreateElvRadio(cardDoctrine, "Electronic Jamming (Censor ***)", 
        "Message passes through, but matching keywords are censored with asterisks.", function()
        CSPAM.db.action = "MASK"
        CSPAM.Engine:InvalidateCache()
        p4.rMask:SetChecked(true)
        p4.rHide:SetChecked(false)
    end, 280)
    rMask:SetPoint("TOPLEFT", 12, -88)
    SetElvTooltip(rMask, "Electronic Jamming", 
        "Allows the message through to your chat frame, but replaces the detected keywords with '***' while keeping item and spell links completely safe.")

    p4.rHide = rHide
    p4.rMask = rMask

    -- Card 2: IFF Whitelist (Width 338, Usable text width 280)
    local cardIFF = CreateElvCard(p4, "IFF SAFE ALLIES (WHITELIST BYPASS)", 
        "Safe allies will bypass the interceptor even if they send blocked keywords.", 338, 135)
    cardIFF:SetPoint("TOPRIGHT", -10, -10)

    local cbFriends = CreateElvCheckBox(cardIFF, "Safe: Friends List", nil, function(c) CSPAM.db.whitelist.friends = c end, 280)
    cbFriends:SetPoint("TOPLEFT", 12, -44)
    SetElvTooltip(cbFriends, "Bypass: Friends List", "Messages from Battle.net and character friends are never intercepted.")

    local cbGuild = CreateElvCheckBox(cardIFF, "Safe: Guild Roster", nil, function(c) CSPAM.db.whitelist.guild = c end, 280)
    cbGuild:SetPoint("TOPLEFT", 12, -72)
    SetElvTooltip(cbGuild, "Bypass: Guild Roster", "Messages from guild members are never intercepted.")

    local cbParty = CreateElvCheckBox(cardIFF, "Safe: Party & Raid Allies", nil, function(c) CSPAM.db.whitelist.party = c end, 280)
    cbParty:SetPoint("TOPLEFT", 12, -100)
    SetElvTooltip(cbParty, "Bypass: Party & Raid Allies", "Messages from members of your current dungeon/raid group bypass the filter.")

    p4.cbFriends = cbFriends
    p4.cbGuild = cbGuild
    p4.cbParty = cbParty

    -- Card 3: Monitored Airspace (Channels) — built from Events.ChannelGroups
    -- so every monitored event has a toggle and the two can never drift
    local channelGroups = (CSPAM.Events and CSPAM.Events.ChannelGroups) or {}
    local airspaceRows = math.ceil(#channelGroups / 2)
    local cardAirspace = CreateElvCard(p4, "MONITORED AIRSPACE (CHAT CHANNELS)",
        "Select which chat channels the C-SPAM radar actively monitors and filters.", 684, 52 + airspaceRows * 46)
    cardAirspace:SetPoint("TOPLEFT", 10, -155)

    p4.channelChecks = {}
    for i, group in ipairs(channelGroups) do
        local col = (i - 1) % 2
        local rowIdx = math.floor((i - 1) / 2)
        local key = group.key
        local cb = CreateElvCheckBox(cardAirspace, group.label, group.sub, function(c)
            CSPAM.db.channelGroups[key] = c
        end, 280)
        cb:SetPoint("TOPLEFT", 12 + col * 343, -44 - rowIdx * 46)
        SetElvTooltip(cb, group.label, group.tooltip)
        p4.channelChecks[key] = cb
    end

    -- Card 4: Evasion Decoders & Interface (Width 684, textWidth 610)
    local cardEvasion = CreateElvCard(p4, "EVASION DECODING & INTERFACE RADAR", 
        "Advanced heuristics that decode bypass tricks, plus Minimap HUD controls.", 684, 150)
    cardEvasion:SetPoint("TOPLEFT", cardAirspace, "BOTTOMLEFT", 0, -8)

    local cbLeet = CreateElvCheckBox(cardEvasion, "Decode Camouflage, Leetspeak & Homoglyphs", 
        "Translates '@' -> 'a', '0' -> 'o', '$' -> 's', '1' -> 'i', 'v' -> 'u', and Russian Cyrillic lookalikes back to standard Latin characters.", function(c)
        CSPAM.db.options.checkLeet = c
        CSPAM.Engine:InvalidateCache()
    end, 610)
    cbLeet:SetPoint("TOPLEFT", 12, -44)
    SetElvTooltip(cbLeet, "Decode Camouflage & Leetspeak", 
        "Translates visual lookalikes before filtering so spammers cannot bypass your blocklist.\n\n" ..
        "• Translates '@' to 'a', '0' to 'o', '$' to 's', '!'/'1' to 'i'.\n" ..
        "• Normalizes Cyrillic lookalikes (e.g. Russian 'а', 'е', 'о', 'р', 'с').",
        "A spammer typing 'tr0mp' or 'b!den' or 'wts b00st' is automatically decoded and intercepted.")

    local cbRepeat = CreateElvCheckBox(cardEvasion, "Collapse Stutter Evasion (e.g. 'traaaash' -> 'trash')", 
        "Collapses runs of 3+ identical letters and spaces between characters ('t.r.u.m.p' -> 'trump').", function(c)
        CSPAM.db.options.collapseRepeats = c
        CSPAM.Engine:InvalidateCache()
    end, 610)
    cbRepeat:SetPoint("TOPLEFT", 12, -78)
    SetElvTooltip(cbRepeat, "Collapse Stutter Evasion", 
        "Prevents players from bypassing filters by dragging out letters or inserting spacing/dots.\n\n" ..
        "• Collapses 3+ repeated characters down to 1.\n" ..
        "• Automatically strips punctuation and space padding.",
        "'trumpppp' and 't r u m p' and 't.r.u.m.p' are automatically recognized as 'trump'.")

    local cbMinimap = CreateElvCheckBox(cardEvasion, "Show C-SPAM Minimap Turret Icon", 
        "Displays the C-SPAM turret icon on your minimap for 1-click console access and quick ARM/DISARM toggles.", function(c) 
        CSPAM.db.options.showMinimap = c 
        if CSPAM.Minimap and CSPAM.Minimap.Refresh then
            CSPAM.Minimap:Refresh()
        end
    end, 610)
    cbMinimap:SetPoint("TOPLEFT", 12, -114)
    SetElvTooltip(cbMinimap, "Minimap Turret Button", 
        "Toggles the C-SPAM minimap button.\n\n" ..
        "• |cff00e5ffLeft-Click:|r Open/Close Tactical Defense Console.\n" ..
        "• |cff00e5ffRight-Click:|r Quick toggle ARM / DISARM.\n" ..
        "• |cff00e5ffDrag:|r Move button around your minimap perimeter.")

    p4.cbLeet = cbLeet
    p4.cbRepeat = cbRepeat
    p4.cbMinimap = cbMinimap

    -- =========================================================================
    -- TAB 5: IMPORT / EXPORT
    -- =========================================================================
    local p5 = contentPanels[5]

    local ieHeader = p5:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    ieHeader:SetPoint("TOPLEFT", 10, -10)
    ieHeader:SetText("THREAT SIGNATURE MATRIX (RAW TELEMETRY / IMPORT & EXPORT)")

    local ieSub = p5:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    ieSub:SetPoint("TOPLEFT", 10, -26)
    ieSub:SetText("Copy your registered threat signatures to share with guildmates, or paste a new list below and click 'Import Matrix Data'.")

    local ieScroll = CreateFrame("ScrollFrame", "CSPAMIEScrollFrame", p5, "UIPanelScrollFrameTemplate")
    ieScroll:SetPoint("TOPLEFT", 10, -46)
    ieScroll:SetPoint("BOTTOMRIGHT", -26, 44)
    ieScroll:EnableMouseWheel(true)
    ieScroll:SetScript("OnMouseWheel", function(self, delta)
        local cur = self:GetVerticalScroll()
        local maxScroll = self:GetVerticalScrollRange()
        local step = 30
        if delta > 0 then
            self:SetVerticalScroll(math.max(0, cur - step))
        else
            self:SetVerticalScroll(math.min(maxScroll, cur + step))
        end
    end)

    local ieEditBox = CreateFrame("EditBox", nil, ieScroll, "BackdropTemplate")
    ieEditBox:SetMultiLine(true)
    ieEditBox:SetMaxLetters(999999)
    ieEditBox:EnableMouse(true)
    ieEditBox:SetAutoFocus(false)
    ieEditBox:SetFontObject("GameFontHighlightSmall")
    ieEditBox:SetWidth(650)
    ieEditBox:SetTextInsets(6, 6, 6, 6)
    ieEditBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    CreateElvBackdrop(ieEditBox, { 0.05, 0.05, 0.07, 0.75 }, C_INNER_BORD, false)
    ieScroll:SetScrollChild(ieEditBox)
    p5.ieEditBox = ieEditBox

    local exportBtn = CreateElvButton(p5, "Export Signatures", 140, 24)
    exportBtn:SetPoint("BOTTOMLEFT", 10, 8)
    exportBtn:SetScript("OnClick", function()
        local lines = {}
        for _, item in ipairs(CSPAM.db.customWords) do
            table.insert(lines, string.format("%s:%s", item.mode or "EXACT", item.text))
        end
        ieEditBox:SetText(table.concat(lines, "\n"))
        ieEditBox:HighlightText()
    end)
    SetElvTooltip(exportBtn, "Export Signatures", "Dumps all your custom threat signatures into the text box formatted as MODE:KEYWORD for easy sharing.")

    local importBtn = CreateElvButton(p5, "Import Matrix Data", 140, 24)
    importBtn:SetPoint("BOTTOMLEFT", exportBtn, "BOTTOMRIGHT", 8, 0)
    importBtn:SetScript("OnClick", function()
        local text = ieEditBox:GetText()

        local existing = {}
        for _, item in ipairs(CSPAM.db.customWords) do
            existing[(item.mode or "EXACT"):upper() .. ":" .. item.text:lower()] = true
        end

        local added, skipped = 0, 0
        for line in text:gmatch("[^\r\n]+") do
            line = line:trim()
            if line ~= "" then
                local mode, word = line:match("^(%w+):(.*)$")
                if mode and CSPAM.Engine:IsValidMode(mode) then
                    mode = mode:upper()
                    word = word:trim()
                else
                    -- Not a recognized MODE: prefix (e.g. a pasted URL like
                    -- "https://..."): treat the whole line as the signature
                    word = line
                    mode = word:find("%s") and "PHRASE" or "EXACT"
                end
                if word ~= "" then
                    local dedupeKey = mode .. ":" .. word:lower()
                    if existing[dedupeKey] then
                        skipped = skipped + 1
                    else
                        existing[dedupeKey] = true
                        table.insert(CSPAM.db.customWords, {
                            text = word,
                            mode = mode,
                            enabled = true,
                            category = "Custom"
                        })
                        added = added + 1
                    end
                end
            end
        end

        CSPAM.Engine:RebuildIndex()
        UI:Refresh()
        DEFAULT_CHAT_FRAME:AddMessage(string.format(L["IE_SUCCESS_DETAIL"] or "Loaded %d new threat signatures (%d duplicates skipped).", added, skipped))
    end)
    SetElvTooltip(importBtn, "Import Matrix Data", "Parses the text box (one signature per line) and adds all entries into your active Threat Matrix.")

    mainFrame:Hide()
    ShowTab(1)
end

function UI:Toggle()
    if not mainFrame then
        self:Init()
    end
    if mainFrame:IsShown() then
        mainFrame:Hide()
    else
        if CSPAM.ClearActiveChatEditBox then
            CSPAM.ClearActiveChatEditBox()
        end
        mainFrame:Show()
        self:Refresh()
    end
end

-- Hook called by Engine.lua when a threat is intercepted. Coalesces bursts:
-- this fires from the chat-filter hot path, so instead of rebuilding the
-- full log list synchronously per message, refreshes are batched to at
-- most four per second.
local logRefreshQueued = false
function UI:OnLogUpdated()
    if not (mainFrame and mainFrame:IsShown() and activeTab == 3) then return end
    if logRefreshQueued then return end
    logRefreshQueued = true
    C_Timer.After(0.25, function()
        logRefreshQueued = false
        UI:Refresh()
    end)
end

-- Called by Engine.lua on every intercept, independent of the log tab and of
-- the logFiltered option, so the tallies keep climbing on whichever tab is up
function UI:OnStatsUpdated()
    if not (mainFrame and mainFrame:IsShown()) then return end
    UpdateStatsReadout()
end

function UI:Refresh()
    if not mainFrame or not mainFrame:IsShown() then return end

    local armed = (CSPAM.db and CSPAM.db.enabled == true)
    if armed then
        mainFrame.masterBtn:SetText("|cff00ff00ARMED|r")
        mainFrame.masterBtn.restBorderCol = C_BORDER_ARMED
        mainFrame.masterBtn:SetBackdropBorderColor(C_BORDER_ARMED[1], C_BORDER_ARMED[2], C_BORDER_ARMED[3], C_BORDER_ARMED[4])
    else
        mainFrame.masterBtn:SetText("|cffff2020DISARMED|r")
        mainFrame.masterBtn.restBorderCol = C_BORDER_DISARMED
        mainFrame.masterBtn:SetBackdropBorderColor(C_BORDER_DISARMED[1], C_BORDER_DISARMED[2], C_BORDER_DISARMED[3], C_BORDER_DISARMED[4])
    end

    UpdateStatsReadout()

    if activeTab == 1 then
        local p1 = contentPanels[1]
        local parent = p1 and p1.scrollContent
        if not parent then return end

        if not parent.rows then parent.rows = {} end
        for _, r in ipairs(parent.rows) do r:Hide() end

        local y = 0
        local rowIndex = 0

        if CSPAM.db and CSPAM.db.customWords then
            for i, item in ipairs(CSPAM.db.customWords) do
                local textMatch = true
                if searchFilter ~= "" then
                    textMatch = item.text:lower():find(searchFilter, 1, true) ~= nil
                end

                if textMatch then
                    rowIndex = rowIndex + 1
                    local row = parent.rows[rowIndex]
                    if not row then
                        row = CreateFrame("Frame", nil, parent, "BackdropTemplate")
                        row:SetSize(656, 24)
                        CreateElvBackdrop(row, C_ROW_ODD, C_ROW_BORDER, false)

                        row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                        row.text:SetPoint("LEFT", 10, 0)
                        -- Bounded short of the mode column: a long REGEX
                        -- signature truncates instead of running under it
                        row.text:SetWidth(320)
                        row.text:SetJustifyH("LEFT")
                        row.text:SetWordWrap(false)

                        row.mode = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                        row.mode:SetPoint("LEFT", 340, 0)

                        local delBtn = CreateElvButton(row, "×", 22, 18, true)
                        delBtn:SetPoint("RIGHT", -6, 0)
                        delBtn:SetScript("OnClick", function(self)
                            local idx = self:GetParent().dataIndex
                            if idx then
                                table.remove(CSPAM.db.customWords, idx)
                                CSPAM.Engine:RebuildIndex()
                                UI:Refresh()
                            end
                        end)
                        row.delBtn = delBtn

                        parent.rows[rowIndex] = row
                    end

                    local bg = (rowIndex % 2 == 0) and C_BG_ROW_ALT or C_ROW_ODD
                    row:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])

                    row:ClearAllPoints()
                    row:SetPoint("TOPLEFT", 0, -y)
                    row.text:SetText(item.text)
                    row.mode:SetText("|cffffd100[" .. (item.mode or "EXACT") .. "]|r")
                    row.dataIndex = i

                    row:Show()
                    y = y + 26
                end
            end
        end

        parent:SetHeight(math.max(y, 380))

    elseif activeTab == 2 then
        local p2 = contentPanels[2]
        if p2 and p2.packCheckboxes and CSPAM.db and CSPAM.db.packs then
            for key, cb in pairs(p2.packCheckboxes) do
                cb:SetChecked(CSPAM.db.packs[key] == true)
            end
        end
        if p2 and p2.detailView and p2.detailView:IsShown() and p2.RefreshDetailRows then
            p2.RefreshDetailRows()
        end

    elseif activeTab == 3 then
        local p3 = contentPanels[3]
        local parent = p3 and p3.logContent
        if not parent then return end

        if not parent.rows then parent.rows = {} end
        for _, r in ipairs(parent.rows) do r:Hide() end

        local y = 0
        local rowIndex = 0

        local now = time()
        local logEntries = CSPAM.db and CSPAM.db.filteredLog
        if logEntries and #logEntries > 0 then
            if p3.emptyMsg then p3.emptyMsg:Hide() end
            for i, entry in ipairs(logEntries) do
                rowIndex = rowIndex + 1
                local row = parent.rows[rowIndex]
                if not row then
                    row = CreateFrame("Frame", nil, parent, "BackdropTemplate")
                    row:SetSize(656, 40)
                    CreateElvBackdrop(row, C_ROW_ODD, C_ROW_BORDER, false)

                    row.age = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                    row.age:SetPoint("TOPRIGHT", -8, -4)
                    row.age:SetJustifyH("RIGHT")

                    row.header = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                    row.header:SetPoint("TOPLEFT", 8, -4)
                    -- Bounded on the right by the age column: a long sender or
                    -- channel name truncates instead of running underneath it
                    row.header:SetPoint("RIGHT", row.age, "LEFT", -6, 0)
                    row.header:SetJustifyH("LEFT")
                    row.header:SetWordWrap(false)

                    row.msg = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                    row.msg:SetPoint("TOPLEFT", 8, -20)
                    row.msg:SetWidth(640)
                    row.msg:SetJustifyH("LEFT")

                    row:SetHyperlinksEnabled(true)
                    row:SetScript("OnHyperlinkClick", function(self, link, text, button)
                        pcall(SetItemRef, link, text, button, self)
                    end)
                    row:SetScript("OnHyperlinkEnter", function(self, link, text)
                        local linkType = link and link:match("^([^:]+)")
                        if linkType and linkType ~= "player" and linkType ~= "channel" then
                            GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
                            local ok = pcall(function() GameTooltip:SetHyperlink(link) end)
                            if ok then
                                GameTooltip:Show()
                            else
                                GameTooltip:Hide()
                            end
                        end
                    end)
                    row:SetScript("OnHyperlinkLeave", function(self)
                        GameTooltip:Hide()
                    end)

                    row:EnableMouseWheel(true)
                    row:SetScript("OnMouseWheel", function(self, delta)
                        local scroll = p3.scrollFrame
                        if scroll and scroll:GetScript("OnMouseWheel") then
                            scroll:GetScript("OnMouseWheel")(scroll, delta)
                        end
                    end)

                    parent.rows[rowIndex] = row
                end

                local bg = (rowIndex % 2 == 0) and C_BG_ROW_ALT or C_ROW_ODD
                row:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])

                row:ClearAllPoints()
                row:SetPoint("TOPLEFT", 0, -y)
                local timeStr = date("%H:%M:%S", entry.timestamp or now)
                local repeats = (entry.count and entry.count > 1) and string.format(" |cffffd100(x%d)|r", entry.count) or ""
                local sender = entry.sender or "Unknown"
                local senderDisplay
                if sender ~= "Unknown" and not sender:find("|H") then
                    senderDisplay = string.format("|Hplayer:%s|h|cffffffff%s|r|h", sender, sender)
                else
                    senderDisplay = string.format("|cffffffff%s|r", sender)
                end
                row.header:SetText(string.format("|cff888888[%s]|r |cff00e5ff[%s]|r %s (|cffff3b30Target: %s|r)%s", timeStr, entry.channel or "Sector", senderDisplay, entry.matched or "Threat", repeats))
                row.msg:SetText(entry.message or "")
                -- Spam ads routinely run past 200 characters and wrap; size
                -- the row to its message so a long one can't spill over the
                -- row beneath it (20 = header band, 6 = bottom padding)
                local rowHeight = math.max(40, math.ceil(20 + (row.msg:GetStringHeight() or 0) + 6))
                row:SetHeight(rowHeight)
                row.entryTime = entry.timestamp
                row.ageText = nil -- pooled row: force a repaint for its new entry
                SetRowAge(row, now)
                row:Show()
                y = y + rowHeight + 2
            end
        else
            if p3.emptyMsg then p3.emptyMsg:Show() end
        end

        UpdateLastHit(now)
        parent:SetHeight(math.max(y, 380))

    elseif activeTab == 4 then
        local p4 = contentPanels[4]
        if p4 and CSPAM.db then
            if p4.rHide then p4.rHide:SetChecked(CSPAM.db.action == "HIDE") end
            if p4.rMask then p4.rMask:SetChecked(CSPAM.db.action == "MASK") end
            if p4.cbFriends then p4.cbFriends:SetChecked(CSPAM.db.whitelist and CSPAM.db.whitelist.friends == true) end
            if p4.cbGuild then p4.cbGuild:SetChecked(CSPAM.db.whitelist and CSPAM.db.whitelist.guild == true) end
            if p4.cbParty then p4.cbParty:SetChecked(CSPAM.db.whitelist and CSPAM.db.whitelist.party == true) end
            if p4.channelChecks and CSPAM.db.channelGroups then
                for key, cb in pairs(p4.channelChecks) do
                    cb:SetChecked(CSPAM.db.channelGroups[key] == true)
                end
            end
            if p4.cbLeet then p4.cbLeet:SetChecked(CSPAM.db.options and CSPAM.db.options.checkLeet ~= false) end
            if p4.cbRepeat then p4.cbRepeat:SetChecked(CSPAM.db.options and CSPAM.db.options.collapseRepeats ~= false) end
            if p4.cbMinimap then p4.cbMinimap:SetChecked(CSPAM.db.options and CSPAM.db.options.showMinimap ~= false) end
        end
    end
end
