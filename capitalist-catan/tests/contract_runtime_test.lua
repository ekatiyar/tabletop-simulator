local Exchange=dofile('exchange.lua')
local Runtime=dofile('runtime.lua')
local makeFixture=dofile('tests/fake_tts.lua')
local tests,failures=0,0
local function eq(a,b) assert(a==b,'expected '..tostring(b)..', got '..tostring(a)) end
local function test(name,body)
    tests=tests+1;local ok,err=pcall(body)
    if ok then print('PASS '..name) else failures=failures+1;print('FAIL '..name..': '..tostring(err)) end
end
local function fixture() return makeFixture(Exchange,Runtime) end
local function roll(r) r.diceRolled({iResult=8}) end
local function saved(f,r) return f.env.JSON.decode(r.save('{}')).capcat_exchange end
local function request(r,c,actor)
    return r.dispatch(actor or 'Red',{type='cancel_future',contract=c.id,revision=c.revision})
end

test('roll chronology survives asynchronous acceptance and save reload then fresh reset clears it',function()
    local f=fixture();f:card('wood','wood','Red');f:card('sheep','sheep','Blue');local r=f:runtime()
    roll(r);local id=f:post(r,{wood=1},{sheep=1});f:accept(r,id)
    roll(r);eq(saved(f,r).state.roll,2);eq(#f:view(r).contracts,0)
    f:advance(4);eq(f:view(r).roll,2);eq(f:view(r).contracts[1].acceptedRoll,2)
    r.load(r.save('{}'));f:advance(4);eq(f:view(r).roll,2);roll(r);eq(f:view(r).roll,3)
    r.reset();eq(f:view(r).roll,0);eq(#f:view(r).contracts,0)
end)

test('rolls during failed settlement recovery and reload do not create an accepted contract',function()
    local f=fixture();f:card('wood','wood','Red');f:card('sheep','sheep','Blue');local r=f:runtime()
    local id=f:post(r,{wood=1},{sheep=1});f.failDeal.wood=true;f:accept(r,id);roll(r);f:advance(7)
    roll(r);local data=saved(f,r);eq(data.state.roll,2);eq(data.pending~=nil,true)
    r.load(r.save('{}'));f.failDeal.wood=nil;f:advance(8)
    eq(f:view(r).roll,2);eq(#f:view(r).contracts,0);eq(saved(f,r).pending,nil)
    eq(f:accept(r,id).ok,true);f:advance(4);eq(f:view(r).contracts[1].acceptedRoll,2)
end)

test('successful future delivery clears pending cancellation only at commit and retains intervening rolls',function()
    local f=fixture();f:card('wood','wood','Red');local r=f:runtime()
    local id=f:post(r,{wood=2},{sheep=2},'future','future');f:accept(r,id)
    local c=f:view(r).contracts[1];eq(request(r,c).ok,true);c=f:view(r).contracts[1]
    local oldRevision=c.revision
    eq(r.dispatch('Red',{type='deliver',contract=c.id,leg=1,items={wood=1}}).ok,true)
    eq(f:view(r).contracts[1].cancellation.by,'Red');roll(r);f:advance(4)
    c=f:view(r).contracts[1];eq(c.cancellation,nil);eq(c.revision>oldRevision,true);eq(c.legs[1].remaining.future.wood,1)
    eq(f:view(r).roll,1);eq(c.acceptedRoll,0)
    eq(r.dispatch('Blue',{type='cancel_future',contract=c.id,revision=oldRevision}).error,'stale_revision')
end)

test('failed future settlement preserves request and can cancel after safe rollback',function()
    local f=fixture();f:card('wood','wood','Red');local r=f:runtime()
    local id=f:post(r,{wood=2},{sheep=2},'future','future');f:accept(r,id)
    local c=f:view(r).contracts[1];request(r,c);c=f:view(r).contracts[1]
    f.failDeal.wood=true;r.dispatch('Red',{type='deliver',contract=c.id,leg=1,items={wood=1}});f:advance(7)
    f.failDeal.wood=nil;r.recover('Red');f:advance(4)
    local after=f:view(r).contracts[1];eq(after.cancellation.by,'Red');eq(after.revision,c.revision)
    eq(after.legs[1].remaining.future.wood,2);eq(request(r,after,'Blue').ok,true)
    eq(f:view(r).contracts[1].status,'Cancelled');eq(r.snapshot().Red.wood,1)
end)

test('consent and completed cancellation survive runtime save reload without moving cards',function()
    local f=fixture();local r=f:runtime();local id=f:post(r,{wood=2},{sheep=2},'future','future');f:accept(r,id)
    request(r,f:view(r).contracts[1]);r.load(r.save('{}'));f:advance(4)
    local c=f:view(r,'Blue').contracts[1];eq(c.cancellation.by,'Red');eq(request(r,c,'Blue').ok,true)
    r.load(r.save('{}'));f:advance(4);c=f:view(r).contracts[1]
    eq(c.status,'Cancelled');eq(c.legs[1].remaining.future.wood,nil);eq(c.legs[2].remaining.future.sheep,nil)
end)

test('non-roll notifications do not increment and unsupported saved state remains exact',function()
    local f=fixture();local r=f:runtime();r.diceRolled(nil);r.diceRolled({iResult=0});eq(f:view(r).roll,0)
    r.changed();f:advance(1);eq(f:view(r).roll,0)
    local payload={schemaVersion=99,state={schemaVersion=99,roll=9}}
    r.load(f.env.JSON.encode({capcat_exchange=payload}));f:advance(4);roll(r)
    eq(saved(f,r).schemaVersion,99);eq(saved(f,r).state.roll,9)
end)

print(string.format('%d contract runtime tests, %d failures',tests,failures))
if failures>0 then os.exit(1) end
