local Exchange=dofile('exchange.lua')
local tests,failures=0,0
local function copy(x)
    if type(x)~='table' then return x end
    local y={};for k,v in pairs(x) do y[k]=copy(v) end;return y
end
local function eq(a,b)
    assert(type(a)==type(b),'different types: '..type(a)..' / '..type(b))
    if type(a)~='table' then assert(a==b,'expected '..tostring(b)..', got '..tostring(a));return end
    for k,v in pairs(a) do eq(v,b[k]) end
    for k in pairs(b) do assert(a[k]~=nil,'missing '..tostring(k)) end
end
local function test(name,body)
    tests=tests+1;local ok,err=pcall(body)
    if ok then print('PASS '..name) else failures=failures+1;print('FAIL '..name..': '..tostring(err)) end
end
local function basket(now,future) return {immediate=now or {},future=future or {}} end
local function fixture(give,receive)
    local f={state=Exchange.propose(nil,nil,{type='reset'},{}),inventory={Red={wood=5},Blue={sheep=5}}}
    function f:act(actor,command)
        local before=copy(self.state)
        local s,transfers,r=Exchange.propose(self.state,actor,command,self.inventory)
        eq(self.state,before);assert(r.ok,r.error);self.state=s
        for _,t in ipairs(transfers) do
            self.inventory[t.from][t.item]=(self.inventory[t.from][t.item] or 0)-t.quantity
            self.inventory[t.to][t.item]=(self.inventory[t.to][t.item] or 0)+t.quantity
        end
        return r,transfers
    end
    function f:reject(actor,command,reason)
        local before=copy(self.state);local s,t,r=Exchange.propose(self.state,actor,command,self.inventory)
        eq(s,nil);eq(t,{});eq(r.error,reason);eq(self.state,before)
    end
    function f:view(seat) return Exchange.view(self.state,seat,self.inventory) end
    function f:command(kind) return {type=kind,contract=self.id,revision=self.state.contracts[self.id].revision} end
    local posted=f:act('Red',{type='post',kind='closed',give=give or basket({wood=1},{wood=3}),receive=receive or basket({sheep=1},{sheep=3})})
    f.id=f:act('Blue',{type='accept',listing=posted.id,revision=f.state.listings[posted.id].revision}).id
    return f
end

test('mutual cancellation removes only all remaining futures and preserves paid cards and accepted terms',function()
    local f=fixture();f:act('Red',{type='deliver',contract=f.id,leg=1,items={wood=1}})
    local terms,inventory=copy(f.state.contracts[f.id].legs),copy(f.inventory)
    f:act('Red',f:command('cancel_future'));eq(f:view('Red').contracts[1].status,'Pending')
    eq(f:view('Blue').contracts[1].cancellation.by,'Red')
    local _,transfers=f:act('Blue',f:command('cancel_future'));eq(transfers,{})
    local c=f:view('Red').contracts[1];eq(c.status,'Cancelled');eq(c.cancellation,nil)
    eq(c.legs[1].cancelled,{wood=2});eq(c.legs[2].cancelled,{sheep=3});eq(c.legs[1].remaining,basket())
    eq(c.legs[2].remaining,basket());eq(c.legs[1].canDeliver,false);eq(f.inventory,inventory)
    for i,leg in ipairs(c.legs) do eq(leg.items,terms[i].items);eq(leg.deliveries,terms[i].deliveries) end
    f:reject('Red',{type='deliver',contract=f.id,leg=1,items={wood=1}},'overdelivery')
end)

test('only participants may consent and only requester may withdraw',function()
    local f=fixture();f:reject('Green',f:command('cancel_future'),'not_participant')
    f:act('Red',f:command('cancel_future'))
    f:reject('Red',f:command('cancel_future'),'already_requested')
    f:reject('Blue',f:command('withdraw_cancellation'),'not_requester')
    f:reject('Green',f:command('withdraw_cancellation'),'not_participant')
    local stale=f:command('cancel_future');f:act('Red',f:command('withdraw_cancellation'))
    eq(f:view('Red').contracts[1].cancellation,nil);f:reject('Blue',stale,'stale_revision')
    f:reject('Red',f:command('withdraw_cancellation'),'no_cancellation_request')
end)

test('successful partial delivery clears consent and invalidates both old approval and withdrawal',function()
    local f=fixture();f:act('Blue',f:command('cancel_future'))
    local approve,withdraw=f:command('cancel_future'),f:command('withdraw_cancellation')
    f:act('Red',{type='deliver',contract=f.id,leg=1,items={wood=1}})
    eq(f:view('Blue').contracts[1].cancellation,nil)
    f:reject('Red',approve,'stale_revision');f:reject('Blue',withdraw,'stale_revision')
    f:act('Red',f:command('cancel_future'));f:act('Blue',f:command('cancel_future'))
    eq(f:view('Red').contracts[1].legs[1].cancelled,{wood=2})
end)

test('failed delivery preserves cancellation consent and revision',function()
    local f=fixture();f:act('Red',f:command('cancel_future'));f.inventory.Red.wood=0
    f:reject('Red',{type='deliver',contract=f.id,leg=1,items={wood=1}},'insufficient_inventory')
    f:act('Blue',f:command('cancel_future'));eq(f:view('Blue').contracts[1].status,'Cancelled')
end)

test('paid contracts and a cancelled contract cannot request cancellation',function()
    local f=fixture(basket({wood=1}),basket())
    eq(f:view('Red').contracts[1].status,'Paid');f:reject('Red',f:command('cancel_future'),'nothing_pending')
    f=fixture();f:act('Blue',f:command('cancel_future'));f:act('Red',f:command('cancel_future'))
    f:reject('Red',f:command('cancel_future'),'nothing_pending')
end)

test('one-sided futures can be cancelled with either participant initiating',function()
    local f=fixture(basket(),basket(nil,{ore=2,sheep=1}))
    f:act('Blue',f:command('cancel_future'));f:act('Red',f:command('cancel_future'))
    local c=f:view('Blue').contracts[1];eq(c.legs[1].cancelled,{});eq(c.legs[2].cancelled,{ore=2,sheep=1})
end)

test('public status does not leak consent revision, readiness or balances',function()
    local f=fixture();f:act('Red',f:command('cancel_future'))
    local public=f:view('Green').contracts[1];eq(public.cancellation,nil);eq(public.revision,nil);eq(public.status,'Pending')
    eq(public.legs[1].readiness,nil);assert(f:view('Blue').contracts[1].revision)
    local poisoned=f:view('Blue');poisoned.contracts[1].cancellation.by='Green'
    eq(f.state.contracts[f.id].cancellation.by,'Red')
end)

test('rolls start at zero, require internal authority, and acceptance records current completed roll',function()
    local f=fixture();eq(f.state.roll,0);eq(f.state.contracts[f.id].acceptedRoll,0)
    f:reject('Red',{type='roll'},'internal_command');f:act(nil,{type='roll'});f:act(nil,{type='roll'})
    eq(f:view('Green').roll,2);eq(f:view('Green').contracts[1].acceptedRoll,0)
    local post=f:act('Red',{type='post',kind='closed',give=basket(nil,{ore=1}),receive=basket()})
    local c=f:act('Blue',{type='accept',listing=post.id,revision=f.state.listings[post.id].revision})
    eq(f.state.contracts[c.id].acceptedRoll,2)
    f:act(nil,{type='reset'});eq(f.state.roll,0);eq(f.state.contracts,{})
end)

test('restore defaults missing roll metadata and contract revisions without mutating source',function()
    local f=fixture();f.state.roll=nil;f.state.contracts[f.id].acceptedRoll=nil;f.state.contracts[f.id].revision=nil
    local before=copy(f.state);local restored,err=Exchange.restore(f.state);assert(restored,err);eq(f.state,before)
    eq(restored.roll,0);eq(restored.contracts[f.id].acceptedRoll,0);assert(restored.contracts[f.id].revision<restored.nextRevision)
    eq(Exchange.restore(restored),restored)
end)

test('restore preserves consent and cancellation allocations and rejects malformed chronology or consent',function()
    local f=fixture();f:act('Red',f:command('cancel_future'));eq(Exchange.restore(f.state),f.state)
    local function bad(edit)
        local source=copy(f.state);edit(source,source.contracts[f.id]);local before=copy(source)
        local s,err=Exchange.restore(source);eq(s,nil);eq(err,'invalid_state');eq(source,before)
    end
    bad(function(s) s.roll=-1 end);bad(function(s,c) c.acceptedRoll=1 end)
    bad(function(s,c) c.cancellation.by='Green' end);bad(function(s,c) c.revision=s.nextRevision end)
    bad(function(s,c) c.legs[1].cancelled={wood=99} end)
    bad(function(s,c) c.legs[1].cancelled={wood=3};c.cancellation=nil end)
    f:act('Blue',f:command('cancel_future'));eq(Exchange.restore(f.state),f.state)
end)

print(string.format('%d contract model tests, %d failures',tests,failures))
if failures>0 then os.exit(1) end
