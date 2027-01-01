local seats = {
  {color = "Orange", mat = "b6e4ed"},
  {color = "Blue",   mat = "23bd98"},
  {color = "White",  mat = "9e438b"},
  {color = "Red",    mat = "13b3e8"},
  {color = "Green",  mat = "3ea773"},
  {color = "Yellow", mat = "1e6675"},
}

local adjustments = {}
local uiValues = {}
local classes = {"Cleric", "Fighter", "Mage", "Thief", "Alien"}
local matDisplays = {}
local cardTypes = {Card = true, CardCustom = true, Deck = true, DeckCustom = true}
local deckTypes = {Deck = true, DeckCustom = true}
local heroBackValues = {
  ["1845922937372589738"] = 1,
  ["1845923589278238277"] = 1,
  ["1845922937372589560"] = 2,
}
local scores = {}

local function setValue(id, value)
  value = tostring(value)
  if uiValues[id] ~= value then
    UI.setValue(id, value)
    uiValues[id] = value
  end
end

local function setAttribute(id, attribute, value)
  local key = id .. ":" .. attribute
  if uiValues[key] ~= value then
    UI.setAttribute(id, attribute, value)
    uiValues[key] = value
  end
end

local function readNotes(notes, kind)
  if not notes or not notes:find('"bossMonsterTreasure"', 1, true) then
    return nil
  end
  local ok, data = pcall(JSON.decode, notes)
  if not ok or type(data) ~= "table" or data.bossMonsterTreasure ~= 1 or data.kind ~= kind then
    return nil
  end
  if type(data.counts) ~= "table" or #data.counts ~= 5 then
    return nil
  end
  for _, count in ipairs(data.counts) do
    if type(count) ~= "number" or count < 0 or count % 1 ~= 0 then
      return nil
    end
  end
  return data.counts
end

local function topTreasure(object, kind)
  if deckTypes[object.type] then
    local cards = object.getObjects()
    local topIndex = object.is_face_down and 1 or #cards
    local topCard = cards[topIndex]
    if topCard then
      local counts = readNotes(topCard.gm_notes, kind)
      if counts then
        return counts
      end
      for index, card in ipairs(cards) do
        if index ~= topIndex and readNotes(card.gm_notes, kind) then
          return false
        end
      end
    end
    return nil
  end
  return readNotes(object.getGMNotes(), kind)
end

local function dungeonTotals(mat, candidates)
  local totals = {0, 0, 0, 0, 0}
  if not mat then
    return totals
  end
  local snaps = mat.getSnapPoints()
  if #snaps < 8 then
    return totals
  end
  local top = {}
  local topHeight = {}
  local topCounts = {}
  for _, object in ipairs(candidates) do
    local pos = mat.positionToLocal(object.getPosition())
    local closest, closestDistance = nil, nil
    for slot = 3, 8 do
      local point = snaps[slot].position
      local dx, dz, dy = pos.x - point.x, pos.z - point.z, pos.y - point.y
      local distance = dx * dx + dz * dz
      if math.abs(dx) <= 1.2 and math.abs(dz) <= 1.2 and dy >= -0.2 and dy <= 1
          and (not closestDistance or distance < closestDistance) then
        closest, closestDistance = slot, distance
      end
    end
    if closest and (not topHeight[closest] or pos.y > topHeight[closest]) then
      local counts = topTreasure(object, closest == 8 and "boss" or "room")
      if counts ~= nil then
        top[closest], topHeight[closest], topCounts[closest] = object, pos.y, counts
      end
    end
  end
  local forward = mat.getTransformForward()
  for slot, object in pairs(top) do
    local orientation = object.getTransformForward()
    local aligned = math.abs(orientation.x * forward.x + orientation.z * forward.z) > 0.5
    if topCounts[slot] and not object.is_face_down and (slot == 8 or aligned) then
      for class = 1, 5 do
        totals[class] = totals[class] + topCounts[slot][class]
      end
    end
  end
  return totals
end

local function heroValue(card, parentDeck)
  if not card.CardID then
    return 0
  end
  local index = math.floor(card.CardID / 100)
  local sheet = (card.CustomDeck or {})[index] or (parentDeck or {})[index]
  local back = sheet and sheet.BackURL and sheet.BackURL:match("/ugc/(%d+)/")
  return heroBackValues[back] or 0
end

local function heroPileValue(object)
  local data = object.getData()
  if not deckTypes[object.type] then
    return heroValue(data)
  end
  local value = 0
  for _, card in ipairs(data.ContainedObjects or {}) do
    value = value + heroValue(card, data.CustomDeck)
  end
  return value
end

local function scoreHeroes(mat, candidates)
  local score = {souls = 0, wounds = 0}
  local snaps = mat.getSnapPoints()
  if #snaps < 10 then
    return score
  end
  for _, object in ipairs(candidates) do
    local pos = mat.positionToLocal(object.getPosition())
    -- The two scoring snaps are below the Boss and last Room.
    for slot = 9, 10 do
      local point = snaps[slot].position
      if math.abs(pos.x - point.x) <= 1.25 and math.abs(pos.z - point.z) <= 1.5
          and pos.y >= point.y - 0.2 and pos.y <= point.y + 2 then
        local kind = object.is_face_down and "souls" or "wounds"
        score[kind] = score[kind] + heroPileValue(object)
        break
      end
    end
  end
  return score
end

function refreshScoreboard()
  if boardVisible ~= 1 then
    return
  end
  local row = 0
  for _, seat in ipairs(seats) do
    local player = Player[seat.color]
    if player.seated then
      row = row + 1
      local name = "p" .. row .. "name"
      setValue(name, player.steam_name)
      setAttribute(name, "color", seat.color)
      local score = scores[seat.color]
      setValue("p" .. row .. "wounds", score and score.wounds or 0)
      setValue("p" .. row .. "souls", score and score.souls or 0)
    end
  end
  for index = 1, #seats do
    setAttribute("p" .. index .. "row", "active", index <= row and "true" or "false")
  end
  setAttribute("scoreGrid", "height", tostring(34 * (row + 1)))
end

local function changeTreasure(color, class, change)
  local offsets = adjustments[color] or {}
  local key = tostring(class)
  if change == "reset" then
    offsets[key] = nil
  else
    offsets[key] = (tonumber(offsets[key]) or 0) + change
  end
  adjustments[color] = offsets
  refreshTreasure()
end

for class = 1, #classes do
  _G["adjustMatTreasure" .. class] = function(mat, playerColor, rightClick)
    if not Player[playerColor].seated then
      return
    end
    for _, seat in ipairs(seats) do
      if seat.mat == mat.getGUID() and Player[seat.color].seated then
        changeTreasure(seat.color, class, rightClick and -1 or 1)
        return
      end
    end
  end
end

function onChat(message, player)
  local name, action = message:lower():match("^!treasure%s+(%a+)%s+(%S+)%s*$")
  local change = ({["+1"] = 1, ["-1"] = -1, reset = "reset"})[action]
  if not (player.seated and change) then
    return
  end
  for class, label in ipairs(classes) do
    if label:lower() == name then
      changeTreasure(player.color, class, change)
      return false
    end
  end
end

function viewMatScore()
end

local function renderMat(seat, mat, totals, leaders, score)
  local offsets = adjustments[seat.color] or {}
  local marks, display = {}, {}
  for class, label in ipairs(classes) do
    local total = totals and totals[class] or 0
    if total > 0 then
      local lead = leaders[class] == seat.color
      local offset = tonumber(offsets[tostring(class)]) or 0
      marks[#marks + 1] = {class = class, label = label, total = total, lead = lead, offset = offset}
      display[#display + 1] = string.format("%d:%d:%s:%d", class, total, tostring(lead), offset)
    end
  end
  if score then
    display[#display + 1] = string.format("score:%d:%d", score.souls, score.wounds)
  end
  local signature = table.concat(display, "|")
  local previous = matDisplays[seat.mat]
  if previous and previous.mat == mat and previous.signature == signature then
    return
  end
  matDisplays[seat.mat] = {mat = mat, signature = signature}
  mat.clearButtons()
  for index, mark in ipairs(marks) do
    mat.createButton({
      click_function = "adjustMatTreasure" .. mark.class,
      function_owner = Global,
      label = mark.label .. " " .. mark.total,
      position = {9.5 + (index - (#marks + 1) / 2) * 2.8, 0.63, -0.8},
      rotation = {0, 0, 0},
      width = 1200,
      height = 320,
      font_size = 200,
      color = mark.lead and {0.79, 0.62, 0.25} or {0.19, 0.17, 0.16},
      font_color = mark.lead and {0.16, 0.11, 0.06} or {0.96, 0.91, 0.81},
      tooltip = string.format("%s%s\nAdjustment: %+d\nLeft-click +1 / Right-click -1\nChat on your mat: !treasure %s reset",
        mark.label, mark.lead and " (sole leader)" or "", mark.offset, mark.label:lower()),
    })
  end
  if score then
    mat.createButton({
      click_function = "viewMatScore",
      function_owner = Global,
      label = "Wounds " .. score.wounds,
      position = {17.8, 0.63, -0.8},
      rotation = {0, 0, 0},
      width = 1200,
      height = 320,
      font_size = 200,
      color = {0.36, 0.16, 0.14},
      font_color = {0.98, 0.87, 0.83},
      tooltip = "Face-up Heroes in your scorekeeping area",
    })
    mat.createButton({
      click_function = "viewMatScore",
      function_owner = Global,
      label = "Souls " .. score.souls,
      position = {20.5, 0.63, -0.8},
      rotation = {0, 0, 0},
      width = 1200,
      height = 320,
      font_size = 200,
      color = {0.34, 0.27, 0.13},
      font_color = {0.98, 0.92, 0.78},
      tooltip = "Face-down Heroes in your scorekeeping area",
    })
  end
end

function refreshTreasure()
  local candidates = {}
  for _, object in ipairs(getObjects()) do
    local held = object.held_by_color
    if cardTypes[object.type] and (not held or held == "") and not object.isSmoothMoving() then
      candidates[#candidates + 1] = object
    end
  end

  local highest, leaders = {0, 0, 0, 0, 0}, {}
  local mats, results = {}, {}
  scores = {}
  for _, seat in ipairs(seats) do
    local mat = getObjectFromGUID(seat.mat)
    mats[seat.mat] = mat
    if mat and Player[seat.color].seated then
      local totals = dungeonTotals(mat, candidates)
      scores[seat.color] = scoreHeroes(mat, candidates)
      local offsets = adjustments[seat.color] or {}
      results[seat.mat] = totals
      for class = 1, #classes do
        local total = math.max(0, totals[class] + (tonumber(offsets[tostring(class)]) or 0))
        totals[class] = total
        if total > highest[class] then
          highest[class], leaders[class] = total, seat.color
        elseif total == highest[class] then
          leaders[class] = nil
        end
      end
    end
  end
  for _, seat in ipairs(seats) do
    local mat = mats[seat.mat]
    if mat then
      renderMat(seat, mat, results[seat.mat], leaders, scores[seat.color])
    end
  end
  refreshScoreboard()
end

function loadTreasure(scriptState)
  if scriptState and scriptState ~= "" then
    local ok, data = pcall(JSON.decode, scriptState)
    if ok and type(data) == "table" then
      adjustments = data.treasureAdjustments or {}
      if data.treasureScoreboardVisible then
        Wait.time(GetSteamNames, 1)
      end
    end
  end
  Wait.time(refreshTreasure, 0.5, -1)
end

function onSave()
  return JSON.encode({
    treasureAdjustments = adjustments,
    treasureScoreboardVisible = boardVisible == 1,
  })
end
