-- SimpleItemExpand
-- TBC Classic Anniversary: Alt+Hover character equipment slots to show a flyout of equippable items.
-- Supports bags, bank (when open), click-to-equip (out of combat), and drag-and-drop.

local ADDON_NAME = "SimpleItemExpand"
local SIE = CreateFrame("Frame", "SimpleItemExpandFrame")

SIE.state = {
  flyout = nil,
  ownerSlot = nil,
  ownerInvSlot = nil,
  hoveredSlot = nil,
  hoveredInvSlot = nil,
  hoveredFlyoutButton = nil,
  bankOpen = false,
  inCombat = false,

  buttons = {},
  maxButtons = 90,
  items = {},

  btnSize = 36,
  btnPad = 6,
  btnCols = 5,

  tooltipGap = 2,
  visibleCount = 0,

  growDown = false,
  refreshPending = false,

  pendingEquip = nil, -- { itemLink, itemID, invSlot }
  pendingMove = nil,  -- { destBag, destSlot }

  isDragging = false,
}

-- Container API (compat: C_Container vs classic globals)
local CAPI = {}
do
  local hasC = (type(C_Container) == "table")

  function CAPI.GetContainerNumSlots(bagID)
    if hasC and C_Container.GetContainerNumSlots then
      return C_Container.GetContainerNumSlots(bagID) or 0
    end
    return GetContainerNumSlots and GetContainerNumSlots(bagID) or 0
  end

  function CAPI.GetContainerItemLink(bagID, slot)
    if hasC and C_Container.GetContainerItemLink then
      return C_Container.GetContainerItemLink(bagID, slot)
    end
    return GetContainerItemLink and GetContainerItemLink(bagID, slot)
  end

  function CAPI.GetContainerItemInfo(bagID, slot)
    if hasC and C_Container.GetContainerItemInfo then
      return C_Container.GetContainerItemInfo(bagID, slot)
    end
    if GetContainerItemInfo then
      local texture, itemCount, locked, quality = GetContainerItemInfo(bagID, slot)
      return { iconFileID = texture, stackCount = itemCount, isLocked = locked, quality = quality }
    end
    return nil
  end

  function CAPI.PickupContainerItem(bagID, slot)
    if hasC and C_Container.PickupContainerItem then
      return C_Container.PickupContainerItem(bagID, slot)
    end
    if PickupContainerItem then
      return PickupContainerItem(bagID, slot)
    end
  end
end

-- Utility
local function GetItemIDFromLink(link)
  if not link then return nil end
  local id = link:match("item:(%d+)")
  return id and tonumber(id) or nil
end

local function HideAllTooltips()
  if GameTooltip then GameTooltip:Hide() end
  if ShoppingTooltip1 then ShoppingTooltip1:Hide() end
  if ShoppingTooltip2 then ShoppingTooltip2:Hide() end
end

local function SetBorderByQuality(btn, quality)
  if not btn or not btn.SetBackdropBorderColor then return end
  if btn.__SIE_SkipQualityBorder then return end

  if quality == nil then
    btn:SetBackdropBorderColor(1.0, 0.82, 0.0, 0.95)
    return
  end

  if ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality] then
    local c = ITEM_QUALITY_COLORS[quality]
    btn:SetBackdropBorderColor(c.r, c.g, c.b, 0.95)
    return
  end

  local q = tonumber(quality) or 1
  if q == 0 then btn:SetBackdropBorderColor(0.62, 0.62, 0.62, 0.95)
  elseif q == 1 then btn:SetBackdropBorderColor(1.00, 1.00, 1.00, 0.95)
  elseif q == 2 then btn:SetBackdropBorderColor(0.12, 1.00, 0.00, 0.95)
  elseif q == 3 then btn:SetBackdropBorderColor(0.00, 0.44, 0.87, 0.95)
  elseif q == 4 then btn:SetBackdropBorderColor(0.64, 0.21, 0.93, 0.95)
  elseif q == 5 then btn:SetBackdropBorderColor(1.00, 0.50, 0.00, 0.95)
  else btn:SetBackdropBorderColor(1.00, 0.82, 0.00, 0.95) end
end

local function ComputeButtonSizeFromSlot(slotBtn)
  local w = slotBtn and slotBtn.GetWidth and slotBtn:GetWidth() or 37
  if w < 28 then w = 37 end
  return math.floor(w + 4)
end

local function ErrorMsg(msg)
  if UIErrorsFrame and UIErrorsFrame.AddMessage then
    UIErrorsFrame:AddMessage(msg, 1.0, 0.1, 0.1)
  end
end

local function FindFirstFreeBagSlot()
  for bag = 0, 4 do
    local slots = CAPI.GetContainerNumSlots(bag)
    for s = 1, slots do
      if not CAPI.GetContainerItemLink(bag, s) then
        return bag, s
      end
    end
  end
  return nil, nil
end

local function EquipFromContainer(bag, slot, invSlot)
  if InCombatLockdown and InCombatLockdown() then return false end
  if not bag or not slot or not invSlot then return false end

  ClearCursor()
  CAPI.PickupContainerItem(bag, slot)
  if CursorHasItem() then
    EquipCursorItem(invSlot)
    ClearCursor()
    return true
  end
  ClearCursor()
  return false
end

local function EquipByNameOrID(itemLink, itemID, invSlot)
  if InCombatLockdown and InCombatLockdown() then return false end
  if not invSlot then return false end
  if not EquipItemByName then return false end

  if itemID then
    EquipItemByName(itemID, invSlot)
    return true
  end
  if itemLink then
    EquipItemByName(itemLink, invSlot)
    return true
  end
  return false
end

local function WithdrawBankItemToBagsAndEquip(bankBag, bankSlot, invSlot, itemLink)
  if InCombatLockdown and InCombatLockdown() then return end
  if not bankBag or not bankSlot or not invSlot then return end

  local destBag, destSlot = FindFirstFreeBagSlot()
  if not destBag then
    ErrorMsg("SimpleItemExpand: No free bag slots (bank item).")
    return
  end

  local itemID = GetItemIDFromLink(itemLink)

  ClearCursor()
  CAPI.PickupContainerItem(bankBag, bankSlot)
  if not CursorHasItem() then
    ClearCursor()
    return
  end

  CAPI.PickupContainerItem(destBag, destSlot)
  ClearCursor()

  SIE.state.pendingMove = { destBag = destBag, destSlot = destSlot }
  SIE.state.pendingEquip = { itemLink = itemLink, itemID = itemID, invSlot = invSlot }

  if SIE.RequestRefresh then SIE:RequestRefresh() end
end

local function PickupForDrag(source, bag, slot)
  if InCombatLockdown and InCombatLockdown() then return false end
  if not (bag and slot) then return false end

  if source == "bank" and not SIE.state.bankOpen then
    ErrorMsg("SimpleItemExpand: Open the bank to drag bank items.")
    return false
  end

  ClearCursor()
  CAPI.PickupContainerItem(bag, slot)
  return CursorHasItem() == true
end

-- Inventory slot mapping
local SLOTID = {}
local function CacheSlotIDs()
  local names = {
    "HeadSlot","NeckSlot","ShoulderSlot","BackSlot","ChestSlot",
    "ShirtSlot","TabardSlot",
    "WristSlot","HandsSlot","WaistSlot","LegsSlot","FeetSlot",
    "Finger0Slot","Finger1Slot","Trinket0Slot","Trinket1Slot",
    "MainHandSlot","SecondaryHandSlot","RangedSlot","AmmoSlot",
  }
  for _, name in ipairs(names) do
    SLOTID[name] = GetInventorySlotInfo(name)
  end
end

local INVTYPE_TO_SLOTS = {}
local function BuildInvTypeMap()
  INVTYPE_TO_SLOTS = {
    INVTYPE_HEAD = { SLOTID.HeadSlot },
    INVTYPE_NECK = { SLOTID.NeckSlot },
    INVTYPE_SHOULDER = { SLOTID.ShoulderSlot },
    INVTYPE_CLOAK = { SLOTID.BackSlot },
    INVTYPE_CHEST = { SLOTID.ChestSlot },
    INVTYPE_ROBE = { SLOTID.ChestSlot },
    INVTYPE_WRIST = { SLOTID.WristSlot },
    INVTYPE_HAND = { SLOTID.HandsSlot },
    INVTYPE_WAIST = { SLOTID.WaistSlot },
    INVTYPE_LEGS = { SLOTID.LegsSlot },
    INVTYPE_FEET = { SLOTID.FeetSlot },

    INVTYPE_BODY = { SLOTID.ShirtSlot },
    INVTYPE_TABARD = { SLOTID.TabardSlot },

    INVTYPE_FINGER = { SLOTID.Finger0Slot, SLOTID.Finger1Slot },
    INVTYPE_TRINKET = { SLOTID.Trinket0Slot, SLOTID.Trinket1Slot },

    INVTYPE_WEAPON = { SLOTID.MainHandSlot, SLOTID.SecondaryHandSlot },
    INVTYPE_WEAPONMAINHAND = { SLOTID.MainHandSlot },
    INVTYPE_WEAPONOFFHAND = { SLOTID.SecondaryHandSlot },
    INVTYPE_2HWEAPON = { SLOTID.MainHandSlot },
    INVTYPE_SHIELD = { SLOTID.SecondaryHandSlot },
    INVTYPE_HOLDABLE = { SLOTID.SecondaryHandSlot },

    INVTYPE_RANGED = { SLOTID.RangedSlot },
    INVTYPE_RANGEDRIGHT = { SLOTID.RangedSlot },
    INVTYPE_THROWN = { SLOTID.RangedSlot },
    INVTYPE_RELIC = { SLOTID.RangedSlot },

    INVTYPE_AMMO = { SLOTID.AmmoSlot },
  }
end

local function SlotAcceptsInvType(invSlot, invType)
  local slots = INVTYPE_TO_SLOTS[invType]
  if not slots then return false end
  for i = 1, #slots do
    if slots[i] == invSlot then return true end
  end
  return false
end

local function GetEquipLocForLink(link)
  if not link then return nil end
  local _, _, _, _, _, _, _, _, equipLoc = GetItemInfo(link)
  if equipLoc and equipLoc ~= "" then return equipLoc end
  if GetItemInfoInstant then
    local _, _, _, instantEquipLoc = GetItemInfoInstant(link)
    if instantEquipLoc and instantEquipLoc ~= "" then return instantEquipLoc end
  end
  return nil
end

local function GetSlotGroup(invSlot)
  if invSlot == SLOTID.Finger0Slot or invSlot == SLOTID.Finger1Slot then
    return { SLOTID.Finger0Slot, SLOTID.Finger1Slot }
  end
  if invSlot == SLOTID.Trinket0Slot or invSlot == SLOTID.Trinket1Slot then
    return { SLOTID.Trinket0Slot, SLOTID.Trinket1Slot }
  end
  return { invSlot }
end

local function GetOtherEquippedSlotIfGrouped(invSlot)
  if invSlot == SLOTID.Finger0Slot then return SLOTID.Finger1Slot end
  if invSlot == SLOTID.Finger1Slot then return SLOTID.Finger0Slot end
  if invSlot == SLOTID.Trinket0Slot then return SLOTID.Trinket1Slot end
  if invSlot == SLOTID.Trinket1Slot then return SLOTID.Trinket0Slot end
  return nil
end

-- Flyout UI
function SIE:EnsureFlyout()
  if self.state.flyout then return end

  local f = CreateFrame("Frame", "SimpleItemExpandFlyout", UIParent)
  self.state.flyout = f
  f:SetFrameStrata("DIALOG")
  f:SetToplevel(true)
  f:EnableMouse(true)
  f:SetClampedToScreen(true)
  f:Hide()

  f:SetScript("OnLeave", function()
    self:MaybeHideFlyout()
  end)
end

function SIE:GetTooltipAnchorButton()
  local btn = self.state.hoveredFlyoutButton
  if not btn or not btn.__sie_index then return nil end

  local idx = btn.__sie_index
  local cols = (self.state.growDown and 1) or self.state.btnCols
  local count = self.state.visibleCount or 0
  if count <= 0 then return btn end

  local row = math.floor((idx - 1) / cols)
  local rightmost = math.min((row + 1) * cols, count)
  return self.state.buttons[rightmost] or btn
end

local function ApplyCompareTooltips()
  if not GameTooltip or not GameTooltip:IsShown() then return end
  if IsShiftKeyDown() and GameTooltip_ShowCompareItem then
    GameTooltip_ShowCompareItem(GameTooltip)
  elseif GameTooltip_HideShoppingTooltips then
    GameTooltip_HideShoppingTooltips(GameTooltip)
  end
end

function SIE:ShowFlyoutButtonTooltip(btn)
  if not btn then return end

  if IsAltKeyDown() and self.state.flyout and self.state.flyout:IsShown() then
    local anchorBtn = self:GetTooltipAnchorButton() or btn
    GameTooltip:SetOwner(anchorBtn, "ANCHOR_NONE")
    GameTooltip:ClearAllPoints()
    GameTooltip:SetPoint("TOPLEFT", anchorBtn, "TOPRIGHT", self.state.tooltipGap, 0)
  else
    GameTooltip:SetOwner(btn, "ANCHOR_TOP")
  end

  if btn.itemLink then
    GameTooltip:SetHyperlink(btn.itemLink)
    ApplyCompareTooltips()
  else
    GameTooltip:SetText("Unequip to backpack", 1, 1, 1)
  end

  GameTooltip:Show()
end

local function CreateItemButton(parent, index)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b.__sie_index = index
  b:EnableMouse(true)

  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")

  b:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8x8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = false,
    edgeSize = 12,
    insets = { left = 2, right = 2, top = 2, bottom = 2 },
  })
  b:SetBackdropColor(0, 0, 0, 0.70)
  b:SetBackdropBorderColor(1.0, 0.82, 0.0, 0.95)

  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetPoint("TOPLEFT", b, "TOPLEFT", 3, -3)
  b.icon:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -3, 3)
  b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

  b:HookScript("OnEnter", function(selfBtn)
    SIE.state.hoveredFlyoutButton = selfBtn
    SIE:ShowFlyoutButtonTooltip(selfBtn)
  end)

  b:HookScript("OnLeave", function(selfBtn)
    if SIE.state.hoveredFlyoutButton == selfBtn then
      SIE.state.hoveredFlyoutButton = nil
    end
    if GameTooltip then GameTooltip:Hide() end
    SIE:MaybeHideFlyout()
  end)

  b:SetScript("OnDragStart", function(selfBtn)
    if selfBtn.__sie_isBackpack then return end
    if InCombatLockdown and InCombatLockdown() then return end

    if selfBtn.source == "bags" or selfBtn.source == "bank" then
      if not (selfBtn.bag and selfBtn.slot) then return end
      local ok = PickupForDrag(selfBtn.source, selfBtn.bag, selfBtn.slot)
      if ok then SIE.state.isDragging = true end
      return
    end

    if selfBtn.source == "equipped" and selfBtn.equippedSlot then
      ClearCursor()
      PickupInventoryItem(selfBtn.equippedSlot)
      if CursorHasItem() then
        SIE.state.isDragging = true
      else
        ClearCursor()
      end
      return
    end
  end)

  b:SetScript("OnDragStop", function()
    if SIE.state.isDragging then
      SIE.state.isDragging = false
      SIE:RequestRefresh()
    end
  end)

  b:SetScript("OnClick", function(selfBtn, button)
    if InCombatLockdown and InCombatLockdown() then return end

    if selfBtn.__sie_isBackpack then
      if selfBtn.targetInvSlot then
        ClearCursor()
        PickupInventoryItem(selfBtn.targetInvSlot)
        if CursorHasItem() then PutItemInBackpack() end
        ClearCursor()
        SIE:RequestRefresh()
      end
      return
    end

    if not selfBtn.targetInvSlot then return end

    if selfBtn.source == "bags" and selfBtn.bag and selfBtn.slot then
      EquipFromContainer(selfBtn.bag, selfBtn.slot, selfBtn.targetInvSlot)
      SIE:RequestRefresh()
      return
    end

    if selfBtn.source == "bank" and SIE.state.bankOpen and selfBtn.bag and selfBtn.slot then
      WithdrawBankItemToBagsAndEquip(selfBtn.bag, selfBtn.slot, selfBtn.targetInvSlot, selfBtn.itemLink)
      return
    end

    if selfBtn.source == "equipped" and selfBtn.itemLink then
      local id = GetItemIDFromLink(selfBtn.itemLink)
      EquipByNameOrID(selfBtn.itemLink, id, selfBtn.targetInvSlot)
      SIE:RequestRefresh()
      return
    end
  end)

  return b
end

function SIE:EnsureButtons()
  local f = self.state.flyout
  if not f then return end
  for i = 1, self.state.maxButtons do
    if not self.state.buttons[i] then
      self.state.buttons[i] = CreateItemButton(f, i)
    end
  end
end

local function LayoutButtons(self, flyout, buttons, count)
  local cols = (self.state.growDown and 1) or self.state.btnCols
  local size = self.state.btnSize
  local pad = self.state.btnPad

  local startX = 8
  local startY = -8

  local rows = math.ceil(count / cols)
  if rows < 1 then rows = 1 end

  for i = 1, #buttons do
    local b = buttons[i]
    if i <= count then
      local r = math.floor((i - 1) / cols)
      local c = (i - 1) % cols
      b:SetSize(size, size)
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", flyout, "TOPLEFT",
        startX + c * (size + pad),
        startY - r * (size + pad))
      b:Show()
    else
      b:Hide()
    end
  end

  local width
  if cols == 1 then
    width = 16 + size
  else
    width = 16 + cols * size + (cols - 1) * pad
  end
  local height = 16 + rows * size + (rows - 1) * pad + 16
  flyout:SetSize(width, height)
end

-- Scanning
local function ShouldSkipHoveredEquipped(invSlot, link)
  local equipped = GetInventoryItemLink("player", invSlot)
  return equipped and link and equipped == link
end

local function MatchesAnySlot(groupSlots, equipLoc)
  for i = 1, #groupSlots do
    if SlotAcceptsInvType(groupSlots[i], equipLoc) then
      return true
    end
  end
  return false
end

local function AddItemIfMatches(self, groupSlots, hoveredInvSlot, link, icon, quality, bag, slot, source)
  if not link then return end
  if ShouldSkipHoveredEquipped(hoveredInvSlot, link) then return end

  local equipLoc = GetEquipLocForLink(link)
  if not equipLoc or equipLoc == "" then return end
  if not MatchesAnySlot(groupSlots, equipLoc) then return end

  table.insert(self.state.items, {
    link = link,
    icon = icon,
    quality = quality,
    bag = bag,
    slot = slot,
    source = source,
  })
end

local function AddEquippedOtherIfNeeded(self, hoveredInvSlot)
  local other = GetOtherEquippedSlotIfGrouped(hoveredInvSlot)
  if not other then return end

  local link = GetInventoryItemLink("player", other)
  if not link then return end
  if ShouldSkipHoveredEquipped(hoveredInvSlot, link) then return end

  local tex = GetInventoryItemTexture("player", other)
  local quality = select(3, GetItemInfo(link))

  table.insert(self.state.items, 1, {
    link = link,
    icon = tex,
    quality = quality,
    bag = nil,
    slot = nil,
    source = "equipped",
    equippedSlot = other,
  })
end

function SIE:ScanForSlotItems(invSlot)
  wipe(self.state.items)
  local groupSlots = GetSlotGroup(invSlot)

  AddEquippedOtherIfNeeded(self, invSlot)

  for bag = 0, 4 do
    local slots = CAPI.GetContainerNumSlots(bag)
    for s = 1, slots do
      local link = CAPI.GetContainerItemLink(bag, s)
      if link then
        local info = CAPI.GetContainerItemInfo(bag, s)
        AddItemIfMatches(self, groupSlots, invSlot, link, info and info.iconFileID, info and info.quality, bag, s, "bags")
      end
    end
  end

  if self.state.bankOpen then
    local slots = CAPI.GetContainerNumSlots(-1)
    for s = 1, slots do
      local link = CAPI.GetContainerItemLink(-1, s)
      if link then
        local info = CAPI.GetContainerItemInfo(-1, s)
        AddItemIfMatches(self, groupSlots, invSlot, link, info and info.iconFileID, info and info.quality, -1, s, "bank")
      end
    end

    for bag = 5, 10 do
      local bslots = CAPI.GetContainerNumSlots(bag)
      if bslots and bslots > 0 then
        for s = 1, bslots do
          local link = CAPI.GetContainerItemLink(bag, s)
          if link then
            local info = CAPI.GetContainerItemInfo(bag, s)
            AddItemIfMatches(self, groupSlots, invSlot, link, info and info.iconFileID, info and info.quality, bag, s, "bank")
          end
        end
      end
    end
  end
end

-- Refresh (throttled)
function SIE:RequestRefresh()
  if self.state.refreshPending then return end
  self.state.refreshPending = true
  if C_Timer and C_Timer.After then
    C_Timer.After(0, function()
      SIE.state.refreshPending = false
      SIE:RefreshFlyout()
    end)
  else
    self.state.refreshPending = false
    SIE:RefreshFlyout()
  end
end

function SIE:RefreshFlyout()
  if not (self.state.ownerSlot and self.state.ownerInvSlot) then return end
  if not (self.state.flyout and self.state.flyout:IsShown()) then return end
  self:ShowFlyout(self.state.ownerSlot, self.state.ownerInvSlot, true)
end

local GROW_DOWN_SLOTS = {}
local function BuildGrowDownSlots(SLOTID)
  GROW_DOWN_SLOTS[SLOTID.MainHandSlot] = true
  GROW_DOWN_SLOTS[SLOTID.SecondaryHandSlot] = true
  GROW_DOWN_SLOTS[SLOTID.RangedSlot] = true
  GROW_DOWN_SLOTS[SLOTID.AmmoSlot] = true
end

-- Show/Hide
function SIE:ShowFlyout(slotBtn, invSlot, isRefresh)
  if self.state.inCombat then return end
  self:EnsureFlyout()
  self:EnsureButtons()

  self.state.btnSize = ComputeButtonSizeFromSlot(slotBtn)

  local f = self.state.flyout
  if CharacterFrame and CharacterFrame:GetFrameLevel() then
    f:SetFrameLevel(CharacterFrame:GetFrameLevel() + 50)
  else
    f:SetFrameLevel(500)
  end

  self.state.ownerSlot = slotBtn
  self.state.ownerInvSlot = invSlot
  self.state.growDown = GROW_DOWN_SLOTS[invSlot] or false

  f:ClearAllPoints()

  if self.state.growDown then
    local slotW = slotBtn:GetWidth() or 37
    local btn = self.state.btnSize
    local flyoutW = 16 + btn
    local x = (slotW / 2) - (flyoutW / 2)
    f:SetPoint("TOPLEFT", slotBtn, "BOTTOMLEFT", x, -4)
  else
    f:SetPoint("TOPLEFT", slotBtn, "TOPRIGHT", 8, 8)
  end

  self:ScanForSlotItems(invSlot)

  local btns = self.state.buttons
  local itemCount = #self.state.items
  local visibleCount = itemCount + 1
  self.state.visibleCount = visibleCount

  do
    local b = btns[1]
    b.__sie_isBackpack = true
    b.itemLink = nil
    b.icon:SetTexture("Interface\\Icons\\INV_Misc_Bag_08")
    b.targetInvSlot = invSlot
    b.source, b.bag, b.slot = nil, nil, nil
    b.equippedSlot = nil
    SetBorderByQuality(b, nil)
  end

  for i = 1, itemCount do
    local b = btns[i + 1]
    local it = self.state.items[i]
    b.__sie_isBackpack = false
    b.itemLink = it.link
    b.icon:SetTexture(it.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
    b.targetInvSlot = invSlot
    b.source = it.source
    b.bag = it.bag
    b.slot = it.slot
    b.equippedSlot = it.equippedSlot
    SetBorderByQuality(b, it.quality)
  end

  for i = visibleCount + 1, #btns do
    local b = btns[i]
    b.__sie_isBackpack = false
    b.itemLink = nil
    b.targetInvSlot = nil
    b.source, b.bag, b.slot = nil, nil, nil
    b.equippedSlot = nil
    SetBorderByQuality(b, nil)
  end

  LayoutButtons(self, f, btns, visibleCount)
  f:Show()

  if not isRefresh then
    self:RequestRefresh()
  end
end

function SIE:HideFlyout()
  if self.state.flyout then self.state.flyout:Hide() end
  self.state.ownerSlot = nil
  self.state.ownerInvSlot = nil
  self.state.visibleCount = 0
end

function SIE:MaybeHideFlyout()
  local f = self.state.flyout
  if not f or not f:IsShown() then return end
  if self.state.isDragging then return end
  if self.state.hoveredSlot then return end
  if self.state.hoveredFlyoutButton then return end
  if IsAltKeyDown() then return end
  self:HideFlyout()
end

-- Slot hooks
local SLOT_BUTTONS = {
  "CharacterHeadSlot","CharacterNeckSlot","CharacterShoulderSlot",
  "CharacterBackSlot","CharacterChestSlot","CharacterShirtSlot","CharacterTabardSlot",
  "CharacterWristSlot","CharacterHandsSlot","CharacterWaistSlot",
  "CharacterLegsSlot","CharacterFeetSlot",
  "CharacterFinger0Slot","CharacterFinger1Slot",
  "CharacterTrinket0Slot","CharacterTrinket1Slot",
  "CharacterMainHandSlot","CharacterSecondaryHandSlot","CharacterRangedSlot","CharacterAmmoSlot",
}

local function HookCharacterSlots()
  for _, btnName in ipairs(SLOT_BUTTONS) do
    local slotBtn = _G[btnName]
    if slotBtn and not slotBtn.__SIE_Hooked then
      slotBtn.__SIE_Hooked = true
      local invSlot = slotBtn:GetID()

      slotBtn:HookScript("OnEnter", function(selfBtn)
        SIE.state.hoveredSlot = selfBtn
        SIE.state.hoveredInvSlot = invSlot

        if IsAltKeyDown() then
          SIE:ShowFlyout(selfBtn, invSlot)

          -- Suppress character-slot tooltip while Alt is held.
          HideAllTooltips()

          -- Some UIs re-show tooltip next frame; suppress once more.
          if C_Timer and C_Timer.After then
            C_Timer.After(0, function()
              if IsAltKeyDown() and SIE.state.hoveredSlot == selfBtn then
                HideAllTooltips()
              end
            end)
          end
        end
      end)

      slotBtn:HookScript("OnLeave", function(selfBtn)
        if SIE.state.hoveredSlot == selfBtn then
          SIE.state.hoveredSlot = nil
          SIE.state.hoveredInvSlot = nil
        end
        SIE:MaybeHideFlyout()
      end)
    end
  end
end

-- Events
SIE:RegisterEvent("ADDON_LOADED")
SIE:RegisterEvent("MODIFIER_STATE_CHANGED")
SIE:RegisterEvent("BANKFRAME_OPENED")
SIE:RegisterEvent("BANKFRAME_CLOSED")
SIE:RegisterEvent("PLAYER_REGEN_DISABLED")
SIE:RegisterEvent("PLAYER_REGEN_ENABLED")
SIE:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
SIE:RegisterEvent("BAG_UPDATE_DELAYED")
SIE:RegisterEvent("PLAYERBANKSLOTS_CHANGED")
SIE:RegisterEvent("PLAYERBANKBAGSLOTS_CHANGED")

SIE:SetScript("OnEvent", function(self, event, ...)
  if event == "ADDON_LOADED" then
    local name = ...
    if name ~= ADDON_NAME then return end
    CacheSlotIDs()
    BuildInvTypeMap()
    BuildGrowDownSlots(SLOTID)
    self:EnsureFlyout()
    HookCharacterSlots()

  elseif event == "MODIFIER_STATE_CHANGED" then
    local key = ...
    if key == "LALT" or key == "RALT" then
      if IsAltKeyDown() then
        if self.state.hoveredSlot and self.state.hoveredInvSlot then
          self:ShowFlyout(self.state.hoveredSlot, self.state.hoveredInvSlot)
        end
        HideAllTooltips()
      else
        self:HideFlyout()
      end
      return
    end

    if key == "LSHIFT" or key == "RSHIFT" then
      if GameTooltip and GameTooltip:IsShown()
        and self.state.hoveredFlyoutButton
        and self.state.hoveredFlyoutButton.itemLink then
        ApplyCompareTooltips()
      end
      return
    end

  elseif event == "BANKFRAME_OPENED" then
    self.state.bankOpen = true
    if self.state.flyout and self.state.flyout:IsShown() then
      self:RequestRefresh()
    end

  elseif event == "BANKFRAME_CLOSED" then
    self.state.bankOpen = false
    self.state.pendingEquip = nil
    self.state.pendingMove = nil
    if self.state.flyout and self.state.flyout:IsShown() then
      self:RequestRefresh()
    end

  elseif event == "PLAYER_REGEN_DISABLED" then
    self.state.inCombat = true
    self:HideFlyout()

  elseif event == "PLAYER_REGEN_ENABLED" then
    self.state.inCombat = false

  elseif event == "PLAYER_EQUIPMENT_CHANGED"
      or event == "PLAYERBANKSLOTS_CHANGED"
      or event == "PLAYERBANKBAGSLOTS_CHANGED" then
    if self.state.flyout and self.state.flyout:IsShown() then
      self:RequestRefresh()
    end

  elseif event == "BAG_UPDATE_DELAYED" then
    if self.state.pendingEquip and self.state.pendingMove then
      local pe = self.state.pendingEquip
      local pm = self.state.pendingMove
      local linkNow = CAPI.GetContainerItemLink(pm.destBag, pm.destSlot)
      if linkNow then
        EquipByNameOrID(pe.itemLink, pe.itemID, pe.invSlot)
        self.state.pendingEquip = nil
        self.state.pendingMove = nil
        self:RequestRefresh()
      end
    end

    if self.state.flyout and self.state.flyout:IsShown() then
      self:RequestRefresh()
    end
  end
end)