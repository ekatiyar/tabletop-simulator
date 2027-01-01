local Exchange = dofile('exchange.lua')
local tests, failures = 0, 0
local seats = {'Orange', 'Red', 'White', 'Purple', 'Blue', 'Green'}
local function check(value, message) if not value then error(message or 'assertion failed', 2) end end
local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= 'table' then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
local function eq(a, b, message) check(same(a, b), message or 'values differ') end
local function clone(value)
    if type(value) ~= 'table' then return value end
    local result = {}; for k, v in pairs(value) do result[k] = clone(v) end; return result
end
local function test(name, body)
    tests = tests + 1
    local ok, err = pcall(body)
    if ok then print('PASS ' .. name) else failures = failures + 1; print('FAIL ' .. name .. ': ' .. tostring(err)) end
end
local function basket(quantities, timing)
    local result = {immediate = {}, future = {}}
    result[timing] = quantities
    return result
end
local function fixture()
    local f = {inventory = {}}
    for _, seat in ipairs(seats) do f.inventory[seat] = {} end
    f.state = assert(Exchange.propose(nil, nil, {type = 'reset'}, f.inventory))
    function f:view(seat) return Exchange.view(self.state, seat or 'Red', self.inventory) end
    function f:act(actor, command)
        local before, inputs, inv = clone(self.state), clone(command), clone(self.inventory)
        local candidate, transfers, result = Exchange.propose(self.state, actor, command, self.inventory)
        eq(self.state, before, 'propose mutated its input state')
        eq(command, inputs, 'propose mutated its command')
        eq(self.inventory, inv, 'propose mutated inventory')
        check(result.ok, tostring(result.error))
        for _, transfer in ipairs(transfers) do
            local held = self.inventory[transfer.from]
            check((held[transfer.item] or 0) >= transfer.quantity, 'unfunded transfer')
            held[transfer.item] = held[transfer.item] - transfer.quantity
            local recipient = self.inventory[transfer.to]
            recipient[transfer.item] = (recipient[transfer.item] or 0) + transfer.quantity
        end
        self.state = candidate
        return result.id, transfers
    end
    function f:reject(actor, command, reason)
        local before, inputs, inv = clone(self.state), clone(command), clone(self.inventory)
        local candidate, transfers, result = Exchange.propose(self.state, actor, command, self.inventory)
        eq(candidate, nil); eq(transfers, {}); eq(result.ok, false); eq(result.error, reason)
        eq(self.state, before, 'rejection mutated state'); eq(command, inputs); eq(self.inventory, inv)
    end
    function f:listing(id)
        for _, listing in ipairs(self:view().listings) do if listing.id == id then return listing end end
        return nil
    end
    function f:bidInfo(id)
        for _, bid in ipairs(self:view().bids) do if bid.id == id then return bid end end
        return nil
    end
    function f:post(kind, quantities, timing)
        return self:act('Red', {type = 'post', kind = kind, bundle = basket(quantities, timing or 'future')})
    end
    function f:bid(id, actor, fixed, consideration, timing)
        return self:act(actor, {type = 'bid', listing = id, revision = self:listing(id).revision,
            fixed = basket(fixed, next(self:listing(id).bundle.immediate) and 'immediate' or 'future'),
            consideration = basket(consideration, timing or 'future')})
    end
    function f:acceptCommand(id, bid)
        return {type = 'accept', listing = id, revision = self:listing(id).revision,
            bid = bid, bidRevision = self:bidInfo(bid).revision}
    end
    function f:accept(id, bid) return self:act('Red', self:acceptCommand(id, bid)) end
    return f
end

for _, kind in ipairs({'open_sell', 'open_buy'}) do
    test(kind .. ' negotiates arbitrary mixed subsets and preserves independent terms', function()
        local f = fixture()
        local id = f:post(kind, {wood = 7, brick = 4})
        local chosen = f:bid(id, 'Blue', {wood = 2, brick = 1}, {ore = 11, sheep = 1})
        local fitting = f:bid(id, 'Green', {brick = 3}, {wheat = 9})
        local oversized = f:bid(id, 'Orange', {wood = 6}, {ore = 1})
        local oldWindow = f:acceptCommand(id, fitting)
        local contract, transfers = f:accept(id, chosen)
        eq(transfers, {}); eq(f:listing(id).bundle, basket({wood = 5, brick = 3}, 'future'))
        eq(f:bidInfo(chosen), nil); eq(f:bidInfo(oversized), nil)
        eq(f:bidInfo(fitting).consideration, basket({wheat = 9}, 'future'))
        f:reject('Red', oldWindow, 'stale_revision')
        local legs = f:view().contracts[1].legs
        eq(f:view().contracts[1].id, contract)
        local fixedLeg = kind == 'open_sell' and legs[1] or legs[2]
        local priceLeg = kind == 'open_sell' and legs[2] or legs[1]
        eq(fixedLeg.items, basket({wood = 2, brick = 1}, 'future')); eq(priceLeg.items, basket({ore = 11, sheep = 1}, 'future'))
        eq(fixedLeg.deliveries, {}); eq(priceLeg.deliveries, {})
        f:accept(id, fitting)
        eq(f:listing(id).bundle, basket({wood = 5}, 'future'))
        local final = f:bid(id, 'White', {wood = 5}, {brick = 2, ore = 3})
        f:accept(id, final)
        eq(f:listing(id), nil); eq(#f:view().bids, 0); eq(#f:view().contracts, 3)
    end)
end

test('bid revision, withdrawal, denial and listing cancellation leave accepted debts intact', function()
    local f = fixture(); local id = f:post('open_sell', {wood = 8})
    local b = f:bid(id, 'Blue', {wood = 2}, {ore = 1})
    local stale = f:acceptCommand(id, b)
    eq(f:bid(id, 'Blue', {wood = 3}, {wheat = 4}), b)
    eq(#f:view().bids, 1); f:reject('Red', stale, 'stale_revision')
    f:reject('Green', {type = 'withdraw', bid = b, revision = f:bidInfo(b).revision}, 'not_owner')
    f:act('Blue', {type = 'withdraw', bid = b, revision = f:bidInfo(b).revision})
    f:reject('Red', stale, 'bid_not_found')
    b = f:bid(id, 'Blue', {wood = 2}, {ore = 1})
    f:act('Red', {type = 'deny', bid = b, revision = f:bidInfo(b).revision})
    eq(f:bidInfo(b), nil)
    b = f:bid(id, 'Blue', {wood = 1}, {sheep = 2}); f:accept(id, b)
    f:bid(id, 'Green', {wood = 2}, {ore = 3})
    f:act('Red', {type = 'cancel', listing = id, revision = f:listing(id).revision})
    eq(#f:view().listings, 0); eq(#f:view().bids, 0)
    eq(f:view().contracts[1].legs[1].remaining, basket({wood = 1}, 'future'))
    eq(f:view().contracts[1].legs[2].remaining, basket({sheep = 2}, 'future'))
end)

test('reconciliation cancels whole immediate sell listing and all dependent bids', function()
    local f = fixture(); f.inventory.Red = {wood = 4, brick = 2}
    local id = f:post('open_sell', {wood = 4, brick = 2}, 'immediate')
    f:bid(id, 'Blue', {wood = 1}, {ore = 2})
    local future = f:post('open_sell', {wood = 100}, 'future')
    f.inventory.Red.brick = 1; f:act(nil, {type = 'reconcile'})
    eq(f:listing(id), nil); eq(#f:view().bids, 0); check(f:listing(future))
end)

test('open buy reconciles bidder fixed side without reserving publisher consideration', function()
    local f = fixture(); f.inventory.Blue = {wood = 3, brick = 2}
    f.inventory.Green = {wood = 1}; local id = f:post('open_buy', {wood = 4, brick = 2}, 'immediate')
    local b = f:bid(id, 'Blue', {wood = 3, brick = 2}, {ore = 6}, 'immediate')
    local g = f:bid(id, 'Green', {wood = 1}, {sheep = 9}, 'future')
    f:act(nil, {type = 'reconcile'}); check(f:bidInfo(b)); check(f:bidInfo(g))
    f:reject('Red', f:acceptCommand(id, b), 'insufficient_inventory')
    f.inventory.Blue.brick = 1; f:act(nil, {type = 'reconcile'})
    eq(f:bidInfo(b), nil); check(f:bidInfo(g)); eq(f:listing(id).bundle, basket({wood = 4, brick = 2}, 'immediate'))
    f:accept(id, g); eq(f:listing(id).bundle, basket({wood = 3, brick = 2}, 'immediate'))
    eq(f.inventory.Red.wood, 1)
end)

test('open sell bidder future payment survives while immediate payment loses backing', function()
    local f = fixture(); local id = f:post('open_sell', {wood = 6})
    f.inventory.Blue = {ore = 2, sheep = 3}
    local b = f:bid(id, 'Blue', {wood = 2}, {ore = 2, sheep = 3}, 'immediate')
    local g = f:bid(id, 'Green', {wood = 4}, {ore = 50}, 'future')
    f.inventory.Blue.ore = 1; f:act(nil, {type = 'reconcile'})
    eq(f:bidInfo(b), nil); check(f:bidInfo(g)); eq(f:listing(id).bundle, basket({wood = 6}, 'future'))
end)

test('readiness follows debtor inventory and remaining amounts for both participants only', function()
    local f = fixture(); local id = f:post('open_sell', {wood = 4, brick = 2, ore = 1})
    local b = f:bid(id, 'Blue', {wood = 4, brick = 2, ore = 1}, {sheep = 3})
    local contract = f:accept(id, b)
    f.inventory.Red = {wood = 1, brick = 2}; f.inventory.Blue = {wood = 99, brick = 99, ore = 99}
    for _, seat in ipairs({'Red', 'Blue'}) do
        local leg = f:view(seat).contracts[1].legs[1]
        eq(leg.readiness, basket({wood = 'yellow', brick = 'green', ore = 'red'}, 'future'))
        eq(leg.canDeliver, seat == 'Red')
    end
    for _, seat in ipairs({'Orange', 'White', 'Purple', 'Green', 'Grey'}) do
        local v = f:view(seat); eq(v.contracts[1].legs[1].readiness, nil)
        eq(v.contracts[1].legs[2].readiness, nil); eq(v.contracts[1].legs[1].canDeliver, false)
    end
    f:act('Red', {type = 'deliver', contract = contract, leg = 1, available = true})
    eq(f:view('Blue').contracts[1].legs[1].readiness, basket({wood = 'red', brick = 'complete', ore = 'red'}, 'future'))
    eq(f:view().contracts[1].legs[2].remaining, basket({sheep = 3}, 'future'))
    f.inventory.Red.wood = 3
    eq(f:view('Blue').contracts[1].legs[1].readiness.future.wood, 'green')
    f:act('Red', {type = 'deliver', contract = contract, leg = 1, items = {wood = 3}})
    f:reject('Red', {type = 'deliver', contract = contract, leg = 1, items = {wood = 1}}, 'overdelivery')
    f:reject('Blue', {type = 'deliver', contract = contract, leg = 1, items = {ore = 1}}, 'not_sender')
end)

test('pending bid projections isolate counterparties and returned projections own nested data', function()
    local f = fixture(); local id = f:post('open_sell', {wood = 4})
    f:bid(id, 'Blue', {wood = 1}, {ore = 2}); f:bid(id, 'Green', {wood = 1}, {wheat = 3})
    eq(#f:view('Red').bids, 2); eq(#f:view('Blue').bids, 1); eq(#f:view('Green').bids, 1)
    eq(#f:view('White').bids, 0); eq(#f:view('Grey').bids, 0)
    local baseline = f:view(); local projected = f:view()
    projected.bids[1].consideration.future.ore = 500; projected.listings[1].bundle.future.wood = 100
    eq(f:view(), baseline)
    local b = f:view().bids[1].id; f:accept(id, b)
    baseline = f:view(); projected = f:view()
    projected.contracts[1].legs[1].items.future.wood = 500
    projected.contracts[1].legs[1].remaining.future.wood = 500
    projected.contracts[1].legs[1].readiness.future.wood = 'green'
    eq(f:view(), baseline)
end)

test('discarding a successful proposal preserves original listings and ids', function()
    local f = fixture(); f.inventory.Red.wood = 4
    local id = f:post('open_sell', {wood = 1}, 'immediate')
    local b = f:bid(id, 'Blue', {wood = 1}, {ore = 2}, 'future')
    local command, before = f:acceptCommand(id, b), clone(f.state)
    local candidate, transfers, result = Exchange.propose(f.state, 'Red', command, f.inventory)
    check(result.ok); eq(transfers, {{from = 'Red', to = 'Blue', item = 'wood', quantity = 1}}); eq(f.state, before)
    eq(#f:view().contracts, 0); check(f:listing(id)); check(f:bidInfo(b))
    local candidateAgain, transfersAgain, resultAgain = Exchange.propose(f.state, 'Red', command, f.inventory)
    eq(candidate, candidateAgain); eq(transfers, transfersAgain); eq(result, resultAgain)
    candidate.listings = {}; candidate.contracts[result.id].legs[1].items.immediate.wood = 90
    eq(f.state, before)
end)

print(string.format('%d regression tests, %d failures', tests, failures))
if failures > 0 then os.exit(1) end
