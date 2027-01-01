local tests, failures = 0, 0
local function equal(actual, expected, message)
    if actual ~= expected then
        error((message or 'values differ') .. ': expected ' .. tostring(expected) .. ', got ' .. tostring(actual), 2)
    end
end
local function test(name, body)
    tests = tests + 1
    local ok, err = pcall(body)
    if ok then print('PASS ' .. name) else failures = failures + 1; print('FAIL ' .. name .. ': ' .. tostring(err)) end
end
local Exchange = dofile('exchange.lua')
local state, inventory = nil, nil
local function reset()
    inventory = {Red = {}, Blue = {}, Green = {}}
    state = assert(Exchange.propose(nil, nil, {type = 'reset'}, inventory))
end
local function act(actor, command)
    local candidate, transfers, result = Exchange.propose(state, actor, command, inventory)
    if candidate then state = candidate end
    return result, transfers, candidate
end
local function success(actor, command)
    local result, transfers = act(actor, command)
    equal(result.ok, true, result.error)
    return result, transfers
end
local function rejected(actor, command, reason)
    local before = state
    local result, transfers, candidate = act(actor, command)
    equal(result.ok, false)
    equal(result.error, reason)
    equal(candidate, nil)
    equal(state, before)
    equal(#transfers, 0)
end
local function basket(quantities, timing)
    local result = {immediate = {}, future = {}}
    result[timing] = quantities
    return result
end
local function closed(give, receive, giveTiming, receiveTiming)
    local r = success('Red', {type = 'post', kind = 'closed', give = basket(give, giveTiming or 'immediate'),
        receive = basket(receive, receiveTiming or 'immediate')})
    return r.id
end
local function open(kind, bundle, timing)
    return success('Red', {type = 'post', kind = kind, bundle = basket(bundle, timing or 'immediate')}).id
end
local function bid(id, actor, fixed, consideration, timing)
    return success(actor, {type = 'bid', listing = id, revision = state.listings[id].revision,
        fixed = basket(fixed, next(state.listings[id].bundle.immediate) and 'immediate' or 'future'),
        consideration = basket(consideration, timing or 'immediate')}).id
end
local function accept(id, actor, bidId)
    local cmd = {type = 'accept', listing = id, revision = state.listings[id].revision, bid = bidId}
    if bidId then cmd.bidRevision = state.bids[bidId].revision end
    return success(actor, cmd)
end
local function leg(contractId, from)
    for i, l in ipairs(state.contracts[contractId].legs) do if l.from == from then return i, l end end
    error('missing leg')
end
local function apply(transfers)
    for _, t in ipairs(transfers) do
        inventory[t.from][t.item] = (inventory[t.from][t.item] or 0) - t.quantity
        if t.to ~= 'bank' then inventory[t.to][t.item] = (inventory[t.to][t.item] or 0) + t.quantity end
    end
end

test('closed swap returns both payments without mutating input or inventory', function()
    reset(); inventory.Red.wood = 2; inventory.Blue.sheep = 4
    local id = closed({wood = 2}, {sheep = 4})
    local before = state
    local r, transfers = accept(id, 'Blue')
    equal(#transfers, 2); equal(inventory.Red.wood, 2)
    equal(before.listings[id].give.immediate.wood, 2); equal(before.contracts[r.id], nil)
    equal(state.listings[id], nil); equal(state.contracts[r.id].legs[1].deliveries[1].items.immediate.wood, 2)
    rejected('Blue', {type = 'accept', listing = id, revision = 1}, 'listing_not_found')
end)

test('closed orders require complete gross outgoing funds, fresh revision and another seat', function()
    reset(); inventory.Red.wood = 2
    local id = closed({wood = 2}, {wood = 1})
    rejected('Blue', {type = 'accept', listing = id, revision = state.listings[id].revision}, 'insufficient_inventory')
    rejected('Red', {type = 'accept', listing = id, revision = state.listings[id].revision}, 'own_listing')
    rejected('Blue', {type = 'accept', listing = id, revision = 0}, 'stale_revision')
    inventory.Blue.wood = 1; inventory.Red.wood = 1
    rejected('Blue', {type = 'accept', listing = id, revision = state.listings[id].revision}, 'insufficient_inventory')
end)

test('input validation rejects invalid seats, bundles and timing', function()
    reset()
    rejected('Black', {type = 'post'}, 'invalid_actor')
    for _, bundle in ipairs({{}, {wood = 0}, {wood = -1}, {wood = 1.5}, {coins = 1}, {gold = math.huge}}) do
        rejected('Red', {type = 'post', kind = 'open_sell', bundle = basket(bundle, 'future')}, 'invalid_bundle')
    end
    rejected('Red', {type = 'post', kind = 'open_sell', bundle = {{item = 'wood', quantity = 1, timing = 'later'}}}, 'invalid_timing')
    rejected('Red', {type = 'post', kind = 'open_sell', bundle = basket({wood = 1}, 'immediate')}, 'insufficient_inventory')
end)

test('open sell accepts negotiated subset, keeps fitting bids and cancels oversized bids', function()
    reset(); inventory.Red.wood = 5; inventory.Blue.sheep = 1; inventory.Green.ore = 3
    local id = open('open_sell', {wood = 5})
    local b = bid(id, 'Blue', {wood = 2}, {sheep = 1})
    local g = bid(id, 'Green', {wood = 3}, {ore = 3})
    local r = accept(id, 'Red', b)
    equal(state.listings[id].bundle.immediate.wood, 3); equal(state.bids[g].consideration.immediate.ore, 3)
    equal(state.contracts[r.id].legs[1].items.immediate.wood, 2)
    inventory.Blue.sheep = 10
    local b2 = bid(id, 'Blue', {wood = 1}, {sheep = 7})
    accept(id, 'Red', b2)
    equal(state.listings[id].bundle.immediate.wood, 2); equal(state.bids[g], nil)
end)

test('open buy works symmetrically without reserving owner payment', function()
    reset(); inventory.Blue.wood = 2; inventory.Red.sheep = 1
    local id = open('open_buy', {wood = 5})
    local b = bid(id, 'Blue', {wood = 2}, {sheep = 1})
    inventory.Red.sheep = 0
    success(nil, {type = 'reconcile'})
    equal(state.bids[b] ~= nil, true)
    rejected('Red', {type = 'accept', listing = id, revision = state.listings[id].revision,
        bid = b, bidRevision = state.bids[b].revision}, 'insufficient_inventory')
    inventory.Red.sheep = 1
    local r, transfers = accept(id, 'Red', b)
    equal(state.listings[id].bundle.immediate.wood, 3)
    local _, l = leg(r.id, 'Blue'); equal(l.items.immediate.wood, 2); equal(#transfers, 2)
end)

test('bid revisions protect acceptance and revised terms replace a single active bid', function()
    reset(); inventory.Red.wood = 5; inventory.Blue.sheep = 4
    local id = open('open_sell', {wood = 5})
    local b = bid(id, 'Blue', {wood = 2}, {sheep = 1})
    local oldRevision = state.bids[b].revision
    local b2 = bid(id, 'Blue', {wood = 3}, {sheep = 4})
    equal(b, b2)
    rejected('Red', {type = 'accept', listing = id, revision = state.listings[id].revision,
        bid = b, bidRevision = oldRevision}, 'stale_revision')
    rejected('Green', {type = 'deny', bid = b, revision = state.bids[b].revision}, 'not_owner')
    success('Blue', {type = 'withdraw', bid = b, revision = state.bids[b].revision})
    equal(state.bids[b], nil)
end)

test('multiasset subset need not use proportional lots and closed bids are forbidden', function()
    reset(); inventory.Red.wood = 5; inventory.Red.brick = 3; inventory.Blue.ore = 1
    local id = open('open_sell', {wood = 5, brick = 3})
    local b = bid(id, 'Blue', {wood = 2, brick = 1}, {ore = 1})
    accept(id, 'Red', b)
    equal(state.listings[id].bundle.immediate.wood, 3); equal(state.listings[id].bundle.immediate.brick, 2)
    rejected('Blue', {type = 'bid', listing = id, revision = state.listings[id].revision,
        fixed = basket({wood = 4}, 'immediate'), consideration = basket({ore = 1}, 'immediate')}, 'invalid_subset')
    local c = closed({wood = 1}, {ore = 1})
    rejected('Blue', {type = 'bid', listing = c, revision = state.listings[c].revision,
        fixed = basket({wood = 1}, 'immediate'), consideration = basket({ore = 1}, 'immediate')}, 'closed_listing')
end)

test('independent reconciliation cancels whole unbacked orders without reserving assets', function()
    reset(); inventory.Red.wood = 5; inventory.Blue.sheep = 1
    local a = closed({wood = 5}, {sheep = 1}); local b = closed({wood = 5}, {ore = 1})
    local future = closed({wood = 10}, {sheep = 1}, 'future')
    local buy = open('open_buy', {brick = 4}, 'future')
    local offer = bid(buy, 'Blue', {brick = 1}, {sheep = 1}, 'future')
    inventory.Red.wood = 4
    success(nil, {type = 'reconcile'})
    equal(state.listings[a], nil); equal(state.listings[b], nil)
    equal(state.listings[future] ~= nil, true); equal(state.bids[offer] ~= nil, true)
end)

test('unbacked bidder immediate side is canceled while future promise survives', function()
    reset(); inventory.Red.wood = 3; inventory.Blue.sheep = 2
    local id = open('open_sell', {wood = 3})
    local b = bid(id, 'Blue', {wood = 1}, {sheep = 2})
    local g = bid(id, 'Green', {wood = 1}, {sheep = 5}, 'future')
    inventory.Blue.sheep = 1; success(nil, {type = 'reconcile'})
    equal(state.bids[b], nil); equal(state.bids[g] ~= nil, true)
end)

test('all timing pairs settle immediate legs only', function()
    for _, a in ipairs({'immediate', 'future'}) do
        for _, b in ipairs({'immediate', 'future'}) do
            reset(); inventory.Red.wood = 1; inventory.Blue.sheep = 1
            local id = closed({wood = 1}, {sheep = 1}, a, b)
            local r, transfers = accept(id, 'Blue')
            equal(#transfers, (a == 'immediate' and 1 or 0) + (b == 'immediate' and 1 or 0))
            equal(#state.contracts[r.id].legs[1].deliveries, a == 'immediate' and 1 or 0)
        end
    end
end)

test('future incremental delivery is sender controlled, bounded and independent', function()
    reset(); local id = closed({wood = 5, sheep = 2}, {ore = 4}, 'future', 'future')
    local c = accept(id, 'Blue').id; local i = leg(c, 'Red')
    inventory.Red.wood = 2; inventory.Red.sheep = 5
    rejected('Blue', {type = 'deliver', contract = c, leg = i, items = {wood = 1}}, 'not_sender')
    rejected('Red', {type = 'deliver', contract = c, leg = i, items = {sheep = 3}}, 'overdelivery')
    rejected('Red', {type = 'deliver', contract = c, leg = i, items = {}}, 'invalid_bundle')
    local _, transfers = success('Red', {type = 'deliver', contract = c, leg = i, available = true})
    apply(transfers)
    local v = Exchange.view(state, 'Blue', inventory)
    equal(v.contracts[1].legs[i].remaining.future.wood, 3); equal(v.contracts[1].legs[i].remaining.future.sheep, nil)
    equal(v.contracts[1].legs[i].readiness.future.wood, 'red'); equal(v.contracts[1].legs[i].readiness.future.sheep, 'complete')
    equal(v.contracts[1].legs[3-i].remaining.future.ore, 4)
    rejected('Red', {type = 'deliver', contract = c, leg = i, available = true}, 'nothing_available')
end)

test('readiness uses debtor inventory, per item and remaining debt, visible to participants only', function()
    reset(); local id = closed({wood = 5, sheep = 2, ore = 1}, {brick = 3}, 'future', 'future')
    local c = accept(id, 'Blue').id; local i = leg(c, 'Red')
    inventory.Red.wood = 2; inventory.Red.sheep = 2
    inventory.Blue.wood = 100
    for _, viewer in ipairs({'Red', 'Blue'}) do
        local l = Exchange.view(state, viewer, inventory).contracts[1].legs[i]
        equal(l.readiness.future.wood, 'yellow'); equal(l.readiness.future.sheep, 'green'); equal(l.readiness.future.ore, 'red')
    end
    equal(Exchange.view(state, 'Green', inventory).contracts[1].legs[i].readiness, nil)
end)

test('pending bids are private and projections do not leak references', function()
    reset(); inventory.Red.wood = 4; inventory.Blue.sheep = 1
    local id = open('open_sell', {wood = 1}, 'future')
    bid(id, 'Blue', {wood = 1}, {sheep = 1})
    equal(#Exchange.view(state, 'Green', inventory).bids, 0)
    equal(#Exchange.view(state, 'Red', inventory).bids, 1)
    equal(#Exchange.view(state, 'Blue', inventory).bids, 1)
    local v = Exchange.view(state, 'Red', inventory)
    v.listings[1].bundle.future.wood = 100; equal(state.listings[id].bundle.future.wood, 1)
end)

test('gold cannot be minted, traded, bid, or delivered', function()
    reset(); inventory.Red = {wood = 4, gold = 100}
    rejected('Red', {type = 'mint', resource = 'wood', quantity = 1}, 'invalid_command')
    rejected('Red', {type = 'post', kind = 'closed', give = basket({wood = 1}, 'immediate'),
        receive = basket({gold = 1}, 'future')}, 'invalid_bundle')
    rejected('Red', {type = 'post', kind = 'open_sell', bundle = basket({gold = 1}, 'immediate')}, 'invalid_bundle')
    local id = open('open_sell', {wood = 1}, 'future')
    rejected('Blue', {type = 'bid', listing = id, revision = state.listings[id].revision,
        fixed = basket({wood = 1}, 'future'), consideration = basket({gold = 1}, 'future')}, 'invalid_bundle')
    local c = accept(closed({wood = 1}, {}, 'future', 'future'), 'Blue').id
    rejected('Red', {type = 'deliver', contract = c, leg = leg(c, 'Red'), items = {gold = 1}}, 'invalid_bundle')
    equal(Exchange.view(state, 'Red', inventory).gold, nil)
end)

test('cancel deny withdraw permissions and revisions protect active terms', function()
    reset(); inventory.Red.wood = 3; inventory.Blue.sheep = 1
    local id = open('open_sell', {wood = 3}); local b = bid(id, 'Blue', {wood = 1}, {sheep = 1})
    rejected('Blue', {type = 'cancel', listing = id, revision = state.listings[id].revision}, 'not_owner')
    success('Red', {type = 'deny', bid = b, revision = state.bids[b].revision})
    equal(state.bids[b], nil)
    b = bid(id, 'Blue', {wood = 1}, {sheep = 1})
    success('Red', {type = 'cancel', listing = id, revision = state.listings[id].revision})
    equal(state.bids[b], nil); equal(state.listings[id], nil)
end)

test('fresh reset clears all durable data and internal commands reject player actors', function()
    reset(); inventory.Red.wood = 4
    closed({wood = 1}, {ore = 1}, 'future', 'future')
    rejected('Red', {type = 'reset'}, 'internal_command')
    success(nil, {type = 'reset'})
    equal(state.gold, nil); equal(next(state.listings), nil); equal(next(state.contracts), nil)
end)

test('closed requests allow nothing offered and incrementally deliver a future gift', function()
    reset()
    local id = closed({}, {sheep = 2}, 'immediate', 'future')
    success(nil, {type = 'reconcile'})
    equal(state.listings[id].give.immediate.sheep, nil)
    local result, transfers = accept(id, 'Blue')
    equal(#transfers, 0)
    equal(#state.contracts[result.id].legs[1].deliveries, 0)
    equal(next(Exchange.view(state, 'Red', inventory).contracts[1].legs[1].remaining.future), nil)
    inventory.Blue.sheep = 1
    success('Blue', {type = 'deliver', contract = result.id, leg = 2, available = true})
    equal(Exchange.view(state, 'Red', inventory).contracts[1].legs[2].remaining.future.sheep, 1)
end)

test('closed gifts transfer only the populated side and retain backing checks', function()
    reset(); inventory.Red.wood = 1
    local id = closed({wood = 1}, {}, 'immediate', 'future')
    local result, transfers = accept(id, 'Blue')
    equal(#transfers, 1); equal(transfers[1].from, 'Red'); equal(transfers[1].to, 'Blue')
    equal(#state.contracts[result.id].legs[2].deliveries, 0)
    id = closed({}, {ore = 1})
    rejected('Blue', {type = 'accept', listing = id, revision = state.listings[id].revision}, 'insufficient_inventory')
end)

test('open buy and sell bids permit zero consideration and partial gifts', function()
    for _, kind in ipairs({'open_buy', 'open_sell'}) do
        reset(); inventory.Red.wood = 2; inventory.Blue.wood = 2
        local id = open(kind, {wood = 2})
        local b = bid(id, 'Blue', {wood = 1}, {})
        success(nil, {type = 'reconcile'})
        local result, transfers = accept(id, 'Red', b)
        equal(#transfers, 1)
        equal(transfers[1].from, kind == 'open_buy' and 'Blue' or 'Red')
        equal(state.listings[id].bundle.immediate.wood, 1)
        local emptyLeg = kind == 'open_buy' and 1 or 2
        equal(#state.contracts[result.id].legs[emptyLeg].deliveries, 0)
    end
end)

test('empty-leg support still rejects empty orders, malformed items and empty delivery', function()
    reset()
    rejected('Red', {type = 'post', kind = 'closed', give = basket({}, 'immediate'), receive = basket({}, 'future')}, 'invalid_bundle')
    for _, bad in ipairs({{wood = 0}, {wood = -1}, {wood = 0.5}, {coins = 1}, false}) do
        rejected('Red', {type = 'post', kind = 'closed', give = type(bad) == 'table' and basket(bad, 'future') or bad, receive = basket({ore = 1}, 'future')}, 'invalid_bundle')
    end
    rejected('Red', {type = 'post', kind = 'closed', receive = basket({ore = 1}, 'future')}, 'invalid_bundle')
    local id = open('open_buy', {wood = 1}, 'future')
    rejected('Blue', {type = 'bid', listing = id, revision = state.listings[id].revision,
        fixed = basket({}, 'future'), consideration = basket({}, 'future')}, 'invalid_bundle')
    local b = bid(id, 'Blue', {wood = 1}, {}, 'future')
    local c = accept(id, 'Red', b).id
    rejected('Blue', {type = 'deliver', contract = c, leg = 2, items = {}}, 'invalid_bundle')
    equal(Exchange.view(state, 'Red', inventory).contracts[1].legs[1].canDeliver, false)
end)

print(string.format('%d tests, %d failures', tests, failures))
if failures > 0 then os.exit(1) end
