local Exchange = {}
local schemaVersion = 3
local seats = {'Orange', 'Red', 'White', 'Purple', 'Blue', 'Green'}
local items = {'wood', 'brick', 'sheep', 'wheat', 'ore'}
local seatSet, itemSet = {}, {}
for _, seat in ipairs(seats) do seatSet[seat] = true end
for _, item in ipairs(items) do itemSet[item] = true end

local function copy(value)
    if type(value) ~= 'table' then return value end
    local result = {}
    for k, v in pairs(value) do result[k] = copy(v) end
    return result
end
local function fail(reason) error(reason, 0) end
local function requireThat(condition, reason) if not condition then fail(reason) end end
local function integer(value)
    return type(value) == 'number' and value > 0 and value < 9007199254740992 and value == math.floor(value)
end
local function bundle(value, allowEmpty)
    requireThat(type(value) == 'table' and (allowEmpty or next(value) ~= nil), 'invalid_bundle')
    for item, quantity in pairs(value) do
        requireThat(itemSet[item] and integer(quantity), 'invalid_bundle')
    end
    return copy(value)
end
local function timing(value)
    requireThat(value == 'immediate' or value == 'future', 'invalid_timing')
    return value
end
local timings = {'immediate', 'future'}
local function empty(value)
    return next(value.immediate) == nil and next(value.future) == nil
end
local function basket(value, allowEmpty)
    requireThat(type(value) == 'table', 'invalid_bundle')
    local result = {immediate = {}, future = {}}
    if value.immediate ~= nil or value.future ~= nil then
        for key in pairs(value) do requireThat(key == 'immediate' or key == 'future', 'invalid_bundle') end
        for _, when in ipairs(timings) do
            local quantities = value[when]
            if quantities == nil then quantities = {} end
            result[when] = bundle(quantities, true)
        end
    else
        local count = 0
        for key, component in pairs(value) do
            count = count + 1
            requireThat(integer(key) and type(component) == 'table', 'invalid_bundle')
            for field in pairs(component) do
                requireThat(field == 'item' or field == 'quantity' or field == 'timing', 'invalid_bundle')
            end
            local item, quantity = component.item, component.quantity
            requireThat(itemSet[item] and integer(quantity), 'invalid_bundle')
            local when = timing(component.timing)
            local total = (result[when][item] or 0) + quantity
            requireThat(integer(total), 'invalid_bundle')
            result[when][item] = total
        end
        for i = 1, count do requireThat(value[i] ~= nil, 'invalid_bundle') end
    end
    requireThat(allowEmpty or not empty(result), 'invalid_bundle')
    return result
end
local function wrap(quantities, when)
    local result = {immediate = {}, future = {}}
    result[when] = copy(quantities)
    return result
end
local function fresh()
    return {schemaVersion = schemaVersion, nextId = 1, nextRevision = 1, roll = 0,
        listings = {}, bids = {}, contracts = {}}
end
local function allocate(state)
    local id = tostring(state.nextId)
    state.nextId = state.nextId + 1
    return id
end
local function revision(state)
    local value = state.nextRevision
    state.nextRevision = value + 1
    return value
end
local function available(inventory, seat, item)
    return (inventory[seat] or {})[item] or 0
end
local function backed(inventory, seat, quantities)
    for item, quantity in pairs(quantities.immediate) do
        if available(inventory, seat, item) < quantity then return false end
    end
    return true
end
local function subset(part, whole)
    for item, quantity in pairs(part) do if quantity > (whole[item] or 0) then return false end end
    return true
end
local function basketSubset(part, whole)
    return subset(part.immediate, whole.immediate) and subset(part.future, whole.future)
end
local function subtract(whole, part)
    for _, when in ipairs(timings) do
        for item, quantity in pairs(part[when]) do
            whole[when][item] = whole[when][item] - quantity
            if whole[when][item] == 0 then whole[when][item] = nil end
        end
    end
end
local function remaining(leg)
    local result = copy(leg.items)
    for _, delivery in ipairs(leg.deliveries) do
        requireThat(basketSubset(delivery.items, result), 'invalid_state')
        subtract(result, delivery.items)
    end
    subtract(result, wrap(leg.cancelled or {}, 'future'))
    return result
end
local function status(contract)
    local pending, cancelled = false, false
    for _, leg in ipairs(contract.legs) do
        pending = pending or next(remaining(leg).future) ~= nil
        cancelled = cancelled or next(leg.cancelled or {}) ~= nil
    end
    return cancelled and 'Cancelled' or (pending and 'Pending' or 'Paid')
end
local function matchingRevision(actual, requested)
    requireThat(actual == requested, 'stale_revision')
end
local function listingFor(state, command)
    local listing = state.listings[command.listing]
    requireThat(listing ~= nil, 'listing_not_found')
    matchingRevision(listing.revision, command.revision)
    return listing
end
local function removeListing(state, id)
    state.listings[id] = nil
    for bidId, bid in pairs(state.bids) do if bid.listing == id then state.bids[bidId] = nil end end
end
local function makeLeg(from, to, quantities)
    return {from = from, to = to, items = copy(quantities), deliveries = {}}
end
local function legsFor(listing, bid, counterparty)
    local owner = listing.owner
    if listing.kind == 'closed' then
        return {makeLeg(owner, counterparty, listing.give),
            makeLeg(counterparty, owner, listing.receive)}
    elseif listing.kind == 'open_sell' then
        return {makeLeg(owner, bid.owner, bid.fixed),
            makeLeg(bid.owner, owner, bid.consideration)}
    end
    return {makeLeg(owner, bid.owner, bid.consideration),
        makeLeg(bid.owner, owner, bid.fixed)}
end
local function pay(transfers, from, to, quantities)
    for _, item in ipairs(items) do
        local quantity = quantities[item]
        if quantity then
            transfers[#transfers + 1] = {from = from, to = to, item = item, quantity = quantity}
        end
    end
end
local function deliver(state, transfers, leg, quantities, when)
    pay(transfers, leg.from, leg.to, quantities)
    leg.deliveries[#leg.deliveries + 1] = {id = allocate(state), items = wrap(quantities, when)}
end

local commands = {}
function commands.post(state, actor, command, inventory)
    requireThat(command.kind == 'closed' or command.kind == 'open_sell' or command.kind == 'open_buy', 'invalid_kind')
    local listing = {id = allocate(state), revision = revision(state), owner = actor, kind = command.kind}
    if listing.kind == 'closed' then
        listing.give, listing.receive = basket(command.give, true), basket(command.receive, true)
        requireThat(not empty(listing.give) or not empty(listing.receive), 'invalid_bundle')
        requireThat(backed(inventory, actor, listing.give), 'insufficient_inventory')
    else
        listing.bundle = basket(command.bundle)
        if listing.kind == 'open_sell' then
            requireThat(backed(inventory, actor, listing.bundle), 'insufficient_inventory')
        end
    end
    state.listings[listing.id] = listing
    return {id = listing.id}
end
function commands.bid(state, actor, command, inventory)
    local listing = listingFor(state, command)
    requireThat(listing.kind ~= 'closed', 'closed_listing')
    requireThat(actor ~= listing.owner, 'own_listing')
    local fixed, consideration = basket(command.fixed), basket(command.consideration, true)
    requireThat(basketSubset(fixed, listing.bundle), 'invalid_subset')
    local outgoing = listing.kind == 'open_sell' and consideration or fixed
    requireThat(backed(inventory, actor, outgoing), 'insufficient_inventory')
    local id = nil
    for bidId, bid in pairs(state.bids) do
        if bid.listing == listing.id and bid.owner == actor then id = bidId; break end
    end
    id = id or allocate(state)
    state.bids[id] = {id = id, revision = revision(state), listing = listing.id,
        owner = actor, fixed = fixed, consideration = consideration}
    return {id = id}
end
function commands.cancel(state, actor, command)
    local listing = listingFor(state, command)
    requireThat(listing.owner == actor, 'not_owner')
    removeListing(state, listing.id)
    return {}
end
local function removeBid(state, actor, command, isDenial)
    local bid = state.bids[command.bid]
    requireThat(bid ~= nil, 'bid_not_found')
    matchingRevision(bid.revision, command.revision)
    local owner = isDenial and state.listings[bid.listing].owner or bid.owner
    requireThat(owner == actor, 'not_owner')
    state.bids[bid.id] = nil
    return {}
end
function commands.deny(state, actor, command) return removeBid(state, actor, command, true) end
function commands.withdraw(state, actor, command) return removeBid(state, actor, command, false) end
function commands.accept(state, actor, command, inventory, transfers)
    local listing = listingFor(state, command)
    local bid = nil
    if listing.kind == 'closed' then
        requireThat(actor ~= listing.owner, 'own_listing')
        requireThat(command.bid == nil, 'closed_listing')
    else
        requireThat(actor == listing.owner, 'not_owner')
        bid = state.bids[command.bid]
        requireThat(bid ~= nil and bid.listing == listing.id, 'bid_not_found')
        matchingRevision(bid.revision, command.bidRevision)
        requireThat(basketSubset(bid.fixed, listing.bundle), 'invalid_subset')
    end
    local legs = legsFor(listing, bid, actor)
    -- Check gross outgoing assets before either leg can credit the other.
    for _, leg in ipairs(legs) do
        requireThat(backed(inventory, leg.from, leg.items), 'insufficient_inventory')
    end
    local id = allocate(state)
    state.contracts[id] = {id = id, listing = listing.id, kind = listing.kind, legs = legs,
        revision = revision(state), acceptedRoll = state.roll or 0}
    for _, leg in ipairs(legs) do
        if next(leg.items.immediate) ~= nil then deliver(state, transfers, leg, leg.items.immediate, 'immediate') end
    end
    if listing.kind == 'closed' then
        removeListing(state, listing.id)
    else
        subtract(listing.bundle, bid.fixed)
        state.bids[bid.id] = nil
        if empty(listing.bundle) then
            removeListing(state, listing.id)
        else
            listing.revision = revision(state)
            for bidId, other in pairs(state.bids) do
                if other.listing == listing.id and not basketSubset(other.fixed, listing.bundle) then state.bids[bidId] = nil end
            end
        end
    end
    return {id = id}
end
function commands.deliver(state, actor, command, inventory, transfers)
    local contract = state.contracts[command.contract]
    requireThat(contract ~= nil, 'contract_not_found')
    local leg = contract.legs[command.leg]
    requireThat(leg ~= nil, 'leg_not_found')
    requireThat(leg.from == actor, 'not_sender')
    requireThat(next(leg.items.future) ~= nil, 'not_future')
    local outstanding, quantities = remaining(leg).future, nil
    if command.available == true then
        quantities = {}
        for item, quantity in pairs(outstanding) do
            local amount = math.min(quantity, available(inventory, actor, item))
            if amount > 0 then quantities[item] = amount end
        end
        requireThat(next(quantities) ~= nil, 'nothing_available')
    else
        quantities = bundle(command.items)
        requireThat(subset(quantities, outstanding), 'overdelivery')
    end
    requireThat(backed(inventory, actor, wrap(quantities, 'immediate')), 'insufficient_inventory')
    deliver(state, transfers, leg, quantities, 'future')
    contract.cancellation = nil
    contract.revision = revision(state)
    return {id = contract.id}
end
local function cancellable(state, actor, command)
    local contract = state.contracts[command.contract]
    requireThat(contract ~= nil, 'contract_not_found')
    requireThat(contract.legs[1].from == actor or contract.legs[2].from == actor, 'not_participant')
    matchingRevision(contract.revision, command.revision)
    requireThat(status(contract) == 'Pending', 'nothing_pending')
    return contract
end
function commands.cancel_future(state, actor, command)
    local contract = cancellable(state, actor, command)
    if contract.cancellation then
        requireThat(contract.cancellation.by ~= actor, 'already_requested')
        for _, leg in ipairs(contract.legs) do leg.cancelled = remaining(leg).future end
        contract.cancellation = nil
    else
        contract.cancellation = {by = actor}
    end
    contract.revision = revision(state)
    return {id = contract.id}
end
function commands.withdraw_cancellation(state, actor, command)
    local contract = cancellable(state, actor, command)
    requireThat(contract.cancellation ~= nil, 'no_cancellation_request')
    requireThat(contract.cancellation.by == actor, 'not_requester')
    contract.cancellation = nil
    contract.revision = revision(state)
    return {id = contract.id}
end
function commands.roll(state)
    local value = (state.roll or 0) + 1
    requireThat(integer(value), 'invalid_quantity')
    state.roll = value
    return {}
end
function commands.reconcile(state, _, _, inventory)
    for id, listing in pairs(state.listings) do
        -- MoonSharp reuses loop registers unless these locals are explicitly initialized.
        local outgoing = nil
        if listing.kind == 'closed' then outgoing = listing.give
        elseif listing.kind == 'open_sell' then outgoing = listing.bundle end
        if outgoing and not backed(inventory, listing.owner, outgoing) then removeListing(state, id) end
    end
    for id, bid in pairs(state.bids) do
        local listing = state.listings[bid.listing]
        if not listing then
            state.bids[id] = nil
        else
            local outgoing = listing.kind == 'open_sell' and bid.consideration or bid.fixed
            if not backed(inventory, bid.owner, outgoing) then state.bids[id] = nil end
        end
    end
    return {}
end

local function restoreState(source)
    requireThat(type(source) == 'table', 'invalid_state')
    requireThat(source.schemaVersion == schemaVersion, 'unsupported_state_version')
    local state = copy(source)
    if state.roll == nil then state.roll = 0 end
    requireThat(state.roll == 0 or integer(state.roll), 'invalid_state')
    requireThat(integer(state.nextId) and integer(state.nextRevision), 'invalid_state')
    for _, key in ipairs({'listings', 'bids', 'contracts'}) do
        requireThat(type(state[key]) == 'table', 'invalid_state')
    end
    local function record(id, value, hasRevision)
        requireThat(type(value) == 'table' and type(id) == 'string' and value.id == id and integer(tonumber(id)), 'invalid_state')
        requireThat(tonumber(id) < state.nextId, 'invalid_state')
        if hasRevision then
            requireThat(integer(value.revision) and value.revision < state.nextRevision and seatSet[value.owner], 'invalid_state')
        end
    end
    for id, listing in pairs(state.listings) do
        record(id, listing, true)
        requireThat(listing.kind == 'closed' or listing.kind == 'open_sell' or listing.kind == 'open_buy', 'invalid_state')
        if listing.kind == 'closed' then
            listing.give = basket(listing.give, true)
            listing.receive = basket(listing.receive, true)
            requireThat(not empty(listing.give) or not empty(listing.receive), 'invalid_state')
        else listing.bundle = basket(listing.bundle) end
    end
    for id, bid in pairs(state.bids) do
        record(id, bid, true)
        local listing = state.listings[bid.listing]
        requireThat(listing and listing.kind ~= 'closed' and bid.owner ~= listing.owner, 'invalid_state')
        bid.fixed = basket(bid.fixed)
        bid.consideration = basket(bid.consideration, true)
        requireThat(basketSubset(bid.fixed, listing.bundle), 'invalid_state')
    end
    for id, contract in pairs(state.contracts) do
        record(id, contract, false)
        if contract.revision == nil then contract.revision = 0 end
        requireThat((contract.revision == 0 or integer(contract.revision)) and contract.revision < state.nextRevision, 'invalid_state')
        if contract.acceptedRoll == nil then contract.acceptedRoll = 0 end
        requireThat((contract.acceptedRoll == 0 or integer(contract.acceptedRoll)) and contract.acceptedRoll <= state.roll, 'invalid_state')
        requireThat(type(contract.legs) == 'table' and #contract.legs == 2, 'invalid_state')
        for _, leg in ipairs(contract.legs) do
            requireThat(seatSet[leg.from] and seatSet[leg.to] and leg.from ~= leg.to, 'invalid_state')
            leg.items = basket(leg.items, true)
            requireThat(type(leg.deliveries) == 'table', 'invalid_state')
            for _, delivery in ipairs(leg.deliveries) do
                record(delivery.id, delivery, false)
                delivery.items = basket(delivery.items)
            end
            if leg.cancelled ~= nil then
                leg.cancelled = bundle(leg.cancelled, true)
                local paid = copy(leg);paid.cancelled = nil
                requireThat(subset(leg.cancelled, remaining(paid).future), 'invalid_state')
            end
            requireThat(next(remaining(leg).immediate) == nil, 'invalid_state')
        end
        requireThat(contract.legs[1].from == contract.legs[2].to and contract.legs[1].to == contract.legs[2].from, 'invalid_state')
        if contract.cancellation ~= nil then
            requireThat(type(contract.cancellation) == 'table' and
                (contract.cancellation.by == contract.legs[1].from or contract.cancellation.by == contract.legs[2].from) and
                status(contract) == 'Pending', 'invalid_state')
        end
        if status(contract) == 'Cancelled' then
            for _, leg in ipairs(contract.legs) do requireThat(empty(remaining(leg)), 'invalid_state') end
        end
    end
    return state
end
function Exchange.restore(state)
    local ok, restored = pcall(restoreState, state)
    if ok then return restored end
    return nil, restored == 'unsupported_state_version' and restored or 'invalid_state'
end

function Exchange.propose(state, actor, command, inventory)
    if type(command) ~= 'table' then return nil, {}, {ok = false, error = 'invalid_command'} end
    local internal = command.type == 'reset' or command.type == 'reconcile' or command.type == 'roll'
    if internal and actor ~= nil then return nil, {}, {ok = false, error = 'internal_command'} end
    if not internal and not seatSet[actor] then return nil, {}, {ok = false, error = 'invalid_actor'} end
    if command.type == 'reset' then return fresh(), {}, {ok = true} end
    if not state or state.schemaVersion ~= schemaVersion then return nil, {}, {ok = false, error = 'invalid_state'} end
    local handler = commands[command.type]
    if not handler then return nil, {}, {ok = false, error = 'invalid_command'} end
    local candidate, transfers = copy(state), {}
    local ok, result = pcall(handler, candidate, actor, command, inventory or {}, transfers)
    if not ok then return nil, {}, {ok = false, error = result} end
    result.ok = true
    return candidate, transfers, result
end

local function ordered(values)
    local result = {}
    for _, value in pairs(values) do result[#result + 1] = copy(value) end
    table.sort(result, function(a, b) return tonumber(a.id) < tonumber(b.id) end)
    return result
end
function Exchange.view(state, viewer, inventory)
    state, inventory = state or fresh(), inventory or {}
    local result = {roll = state.roll or 0, listings = ordered(state.listings), bids = {}, contracts = ordered(state.contracts)}
    for _, bid in ipairs(ordered(state.bids)) do
        local listing = state.listings[bid.listing]
        if bid.owner == viewer or (listing and listing.owner == viewer) then result.bids[#result.bids + 1] = bid end
    end
    for _, contract in ipairs(result.contracts) do
        local participant = contract.legs[1].from == viewer or contract.legs[2].from == viewer
        contract.status = status(contract)
        if not participant then contract.revision, contract.cancellation = nil, nil end
        for _, leg in ipairs(contract.legs) do
            leg.remaining = remaining(leg)
            if participant then
                leg.readiness = {}
                for _, when in ipairs(timings) do
                    leg.readiness[when] = {}
                    for item in pairs(leg.items[when]) do
                        local quantity = leg.remaining[when][item]
                        local held = available(inventory, leg.from, item)
                        leg.readiness[when][item] = not quantity and
                            (when == 'future' and (leg.cancelled or {})[item] and 'cancelled' or 'complete') or
                            (held >= quantity and 'green' or (held > 0 and 'yellow' or 'red'))
                    end
                end
            end
            leg.canDeliver = leg.from == viewer and next(leg.remaining.future) ~= nil
        end
    end
    return result
end

return Exchange
