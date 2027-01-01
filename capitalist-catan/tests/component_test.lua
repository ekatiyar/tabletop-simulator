local Exchange = dofile('exchange.lua')
local tests, failures = 0, 0
local function clone(x)
    if type(x) ~= 'table' then return x end
    local y = {}; for k,v in pairs(x) do y[k] = clone(v) end; return y
end
local function eq(a,b)
    if type(a) ~= type(b) then error('different types',2) end
    if type(a) ~= 'table' then assert(a == b, 'expected '..tostring(b)..', got '..tostring(a)); return end
    for k,v in pairs(a) do eq(v,b[k]) end
    for k in pairs(b) do assert(a[k] ~= nil, 'missing '..tostring(k)) end
end
local function test(name, body)
    tests = tests + 1
    local ok, err = pcall(body)
    if ok then print('PASS '..name) else failures = failures + 1; print('FAIL '..name..': '..tostring(err)) end
end
local function basket(now, future) return {immediate=now or {}, future=future or {}} end
local function fixture()
    local f = {state=Exchange.propose(nil,nil,{type='reset'},{}), inventory={Red={},Blue={},Green={}}}
    function f:act(actor,command)
        local before, input, inv = clone(self.state),clone(command),clone(self.inventory)
        local candidate, transfers, result = Exchange.propose(self.state,actor,command,self.inventory)
        eq(self.state,before);eq(command,input);eq(self.inventory,inv)
        assert(result.ok,result.error)
        for _,t in ipairs(transfers) do
            assert((self.inventory[t.from][t.item] or 0)>=t.quantity)
            self.inventory[t.from][t.item]=(self.inventory[t.from][t.item] or 0)-t.quantity
            self.inventory[t.to][t.item]=(self.inventory[t.to][t.item] or 0)+t.quantity
        end
        self.state=candidate;return result.id,transfers
    end
    function f:reject(actor,command,reason)
        local before=clone(self.state)
        local candidate,transfers,result=Exchange.propose(self.state,actor,command,self.inventory)
        eq(candidate,nil);eq(transfers,{});eq(result.error,reason);eq(self.state,before)
    end
    function f:closed(give,receive) return self:act('Red',{type='post',kind='closed',give=give,receive=receive}) end
    function f:accept(id,bid)
        return self:act(bid and 'Red' or 'Blue',{type='accept',listing=id,revision=self.state.listings[id].revision,
            bid=bid,bidRevision=bid and self.state.bids[bid].revision})
    end
    function f:bid(id,seat,fixed,consideration)
        return self:act(seat,{type='bid',listing=id,revision=self.state.listings[id].revision,fixed=fixed,consideration=consideration})
    end
    function f:view(seat) return Exchange.view(self.state,seat or 'Red',self.inventory) end
    return f
end

test('components merge duplicates without merging delivery timings or mutating inputs',function()
    local f=fixture();f.inventory.Red.wood=3
    local id=f:closed({{item='wood',quantity=1,timing='immediate'},{item='wood',quantity=2,timing='immediate'},
        {item='wood',quantity=4,timing='future'},{item='wheat',quantity=2,timing='future'}},basket(nil,{ore=1}))
    eq(f.state.schemaVersion,3);eq(f.state.listings[id].give,basket({wood=3},{wood=4,wheat=2}))
    eq(f.state.listings[id].giveTiming,nil)
end)

test('malformed components and overflowing duplicate quantities fail atomically',function()
    local f=fixture()
    for _,bad in ipairs({{{item='wood',quantity=0,timing='future'}},{{item='wood',quantity=1.5,timing='future'}},
        {{item='coins',quantity=1,timing='future'}},{{item='wood',quantity=9007199254740991,timing='future'},
        {item='wood',quantity=1,timing='future'}},{future={wood=1},extra={}},{immediate={},future=false},{immediate=false,future={wood=1}}, {[2]={item='wood',quantity=1,timing='future'}}}) do
        f:reject('Red',{type='post',kind='closed',give=bad,receive=basket(nil,{ore=1})},'invalid_bundle')
    end
    f:reject('Red',{type='post',kind='closed',give={{item='wood',quantity=1,timing='later'}},receive=basket()},'invalid_timing')
end)

test('mixed acceptance pays Now buckets and incremental deliveries target only Future',function()
    local f=fixture();f.inventory.Red={wood=3};f.inventory.Blue={sheep=1}
    local id=f:closed(basket({wood=2},{wood=4,ore=2}),basket({sheep=1},{brick=3}))
    local c,transfers=f:accept(id);eq(#transfers,2)
    local leg=f.state.contracts[c].legs[1]
    eq(leg.items,basket({wood=2},{wood=4,ore=2}));eq(leg.deliveries[1].items,basket({wood=2}))
    eq(f:view().contracts[1].legs[1].remaining,basket(nil,{wood=4,ore=2}))
    eq(f:view('Blue').contracts[1].legs[1].readiness,{immediate={wood='complete'},future={wood='yellow',ore='red'}})
    eq(f:view('Green').contracts[1].legs[1].readiness,nil)
    f:act('Red',{type='deliver',contract=c,leg=1,items={wood=1}})
    eq(leg.items,basket({wood=2},{wood=4,ore=2}))
    eq(f:view().contracts[1].legs[1].remaining,basket(nil,{wood=3,ore=2}))
    eq(f.state.contracts[c].legs[1].deliveries[2].items,basket(nil,{wood=1}))
    f:reject('Red',{type='deliver',contract=c,leg=1,items={sheep=1}},'overdelivery')
    f.inventory.Red={wood=9,ore=1}
    f:act('Red',{type='deliver',contract=c,leg=1,available=true})
    eq(f:view().contracts[1].legs[1].remaining,basket(nil,{ore=1}))
    eq(f:view().contracts[1].legs[1].readiness.future.wood,'complete')
    eq(f:view().contracts[1].legs[2].remaining,basket(nil,{brick=3}))
end)

test('Now backing is gross and ignores future promises and incoming payments',function()
    local f=fixture();f.inventory.Red={wood=2};f.inventory.Blue={wood=1}
    local id=f:closed(basket({wood=2},{ore=100}),basket({wood=2},{wood=100}))
    f:reject('Blue',{type='accept',listing=id,revision=f.state.listings[id].revision},'insufficient_inventory')
    eq(next(f.state.contracts),nil)
    f.inventory.Blue.wood=2;f:accept(id)
    eq(f.inventory.Red.wood,2);eq(f.inventory.Blue.wood,2)
end)

for _,kind in ipairs({'open_sell','open_buy'}) do
    test(kind..' partial fills preserve timing buckets and invalidate stale or oversized bids',function()
        local f=fixture();f.inventory.Red={wood=4};f.inventory.Blue={wood=4};f.inventory.Green={wood=4}
        local id=f:act('Red',{type='post',kind=kind,bundle=basket({wood=4},{wood=5,brick=1})})
        local b=f:bid(id,'Blue',basket({wood=2},{wood=1}),basket(nil,{ore=2}))
        local fitting=f:bid(id,'Green',basket(nil,{wood=4}),basket())
        local big=f:bid(id,'Orange',basket(nil,{wood=5}),basket())
        local revision=f.state.listings[id].revision
        f:accept(id,b)
        eq(f.state.listings[id].bundle,basket({wood=2},{wood=4,brick=1}))
        assert(f.state.bids[fitting]);eq(f.state.bids[big],nil)
        f:reject('Red',{type='accept',listing=id,revision=revision,bid=fitting,bidRevision=f.state.bids[fitting].revision},'stale_revision')
        f:reject('Blue',{type='bid',listing=id,revision=f.state.listings[id].revision,fixed=basket({brick=1}),consideration=basket()},'invalid_subset')
    end)
end

test('losing any Now backing cancels whole mixed listing or bid, never a future contract',function()
    local f=fixture();f.inventory.Red={wood=2};f.inventory.Blue={sheep=1}
    local id=f:act('Red',{type='post',kind='open_sell',bundle=basket({wood=2},{wood=10})})
    local b=f:bid(id,'Blue',basket({wood=1},{wood=2}),basket({sheep=1},{ore=20}))
    f.inventory.Blue.sheep=0;f:act(nil,{type='reconcile'});eq(f.state.bids[b],nil)
    b=f:bid(id,'Blue',basket(nil,{wood=1}),basket())
    local c=f:accept(id,b);f.inventory.Red.wood=1;f:act(nil,{type='reconcile'})
    eq(f.state.listings[id],nil);assert(f.state.contracts[c])
end)

test('empty sides create no deliveries and both-empty orders remain invalid',function()
    local f=fixture();local id=f:closed(basket(),basket(nil,{sheep=2}));local c=f:accept(id)
    eq(f.state.contracts[c].legs[1].deliveries,{});eq(f:view().contracts[1].legs[1].canDeliver,false)
    f:reject('Red',{type='post',kind='closed',give=basket(),receive=basket()},'invalid_bundle')
end)

local function partialState()
    local f=fixture()
    local id=f:closed(basket(nil,{wood=2}),basket(nil,{ore=4}))
    local contract=f:accept(id)
    f.inventory.Blue.ore=2
    f:act('Blue',{type='deliver',contract=contract,leg=2,items={ore=2}})
    return f.state,contract
end

test('restore preserves original terms and exact partial delivery allocations immutably',function()
    local original,id=partialState();local restored=assert(Exchange.restore(original));eq(restored,original)
    local leg=Exchange.view(restored,'Blue',{}).contracts[1].legs[2]
    eq(leg.items,basket(nil,{ore=4}));eq(leg.remaining,basket(nil,{ore=2}))
    eq(leg.deliveries[1].items,basket(nil,{ore=2}))
    restored.contracts[id].legs[2].deliveries[1].items.future.ore=1
    eq(original.contracts[id].legs[2].deliveries[1].items.future.ore,2)
end)

test('restore rejects unknown versions and corrupt allocations without erasing the input',function()
    local s=partialState();s.schemaVersion=99;local before=clone(s)
    local restored,err=Exchange.restore(s);eq(restored,nil);eq(err,'unsupported_state_version');eq(s,before)
    local id;s,id=partialState();s.contracts[id].legs[2].deliveries[1].items.future.ore=9
    restored,err=Exchange.restore(s);eq(restored,nil);eq(err,'invalid_state')
end)

print(string.format('%d component tests, %d failures',tests,failures))
if failures>0 then os.exit(1) end
