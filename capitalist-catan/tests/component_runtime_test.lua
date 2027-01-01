local Exchange=dofile('exchange.lua')
local Runtime=dofile('runtime.lua')
local makeFixture=dofile('tests/fake_tts.lua')
local tests,failures=0,0
local function eq(a,b) assert(a==b,'expected '..tostring(b)..', got '..tostring(a)) end
local function basket(now,future) return {immediate=now or {},future=future or {}} end
local function test(name,body)
    tests=tests+1;local ok,err=pcall(body)
    if ok then print('PASS '..name) else failures=failures+1;print('FAIL '..name..': '..tostring(err)) end
end
local function fixture() return makeFixture(Exchange,Runtime) end
local function savedState()
    local s=Exchange.propose(nil,nil,{type='reset'},{});s.nextId=20;s.nextRevision=4
    s.listings['1']={id='1',owner='Red',revision=1,kind='closed',give=basket({wood=1}),receive=basket(nil,{sheep=1})}
    s.contracts['5']={id='5',kind='closed',listing='3',legs={
        {from='Red',to='Blue',items=basket(),deliveries={}},
        {from='Blue',to='Red',items=basket(nil,{ore=3}),deliveries={{id='6',items=basket(nil,{ore=1})}}}}}
    return s
end

test('mixed resource acceptance commits all Now buckets only after receipt',function()
    local f=fixture();f:card('a','wood','Red');f:card('b','sheep','Blue');f:card('c','brick','Red')
    local r=f:runtime()
    local p=r.dispatch('Red',{type='post',kind='closed',give=basket({wood=1,brick=1},{wood=3}),receive=basket({sheep=1},{wheat=4})})
    eq(p.ok,true);eq(f:accept(r,p.id).ok,true)
    eq(#f:view(r).contracts,0)
    f:advance(4);eq(#f:view(r).contracts,1);eq(r.snapshot().Blue.brick,1)
    eq(f:view(r).contracts[1].legs[1].remaining.future.wood,3)
    eq(f:view(r).contracts[1].legs[2].remaining.future.wheat,4)
end)

test('failed mixed acceptance rolls cards back without recording future debt',function()
    local f=fixture();f:card('a','wood','Red');f:card('b','sheep','Blue');f:card('c','brick','Red')
    local r=f:runtime()
    local p=r.dispatch('Red',{type='post',kind='closed',give=basket({wood=1,brick=1},{ore=5}),receive=basket({sheep=1},{wheat=4})})
    eq(p.ok,true);f.failDeal.a=true;eq(f:accept(r,p.id).ok,true)
    f:advance(7);f.failDeal.a=nil;r.recover('Red');f:advance(4)
    eq(#f:view(r).contracts,0);eq(#f:view(r).listings,1);eq(r.snapshot().Red.brick,1)
    eq(r.snapshot().Red.wood,1);eq(r.snapshot().Blue.sheep,1)
end)

test('saved pending journal recovers original cards before reconciling offers',function()
    local f=fixture();f:card('a','wood','Blue');local s=savedState()
    local original=f.env.JSON.encode({legacy='keep',capcat_exchange={schemaVersion=3,state=s,
        pending={phase='delivering',actor='Red',cards={{guid='a',from='Red',to='Blue',item='wood'}},locks={}}}})
    local r=f:runtime(original)
    eq(r.snapshot().Red.wood,1);eq(r.snapshot().Blue.wood,nil)
    eq(#f:view(r).listings,1);eq(#f:view(r).contracts,1)
    eq(f:view(r).contracts[1].legs[2].remaining.future.ore,2)
    local saved=f.env.JSON.decode(r.save(f.env.JSON.encode({legacy='keep'})))
    eq(saved.legacy,'keep');eq(saved.capcat_exchange.schemaVersion,3);eq(saved.capcat_exchange.state.schemaVersion,3)
    eq(saved.capcat_exchange.pending,nil);eq(s.contracts['5'].legs[2].deliveries[1].items.future.ore,1)
    r.load(f.env.JSON.encode(saved));f:advance(4);eq(#f:view(r).listings,1)
end)

test('missing journal card blocks mutation and preserves debt until exact recovery',function()
    local f=fixture();local s=savedState()
    local r=f:runtime(f.env.JSON.encode({capcat_exchange={schemaVersion=3,state=s,
        pending={phase='staging',actor='Red',cards={{guid='original',from='Red',to='Blue',item='wood'}},locks={}}}}))
    eq(r.dispatch('Red',{type='post'}).error,'recovery_required')
    local saved=f.env.JSON.decode(r.save('{}')).capcat_exchange
    eq(saved.pending.cards[1].guid,'original');eq(saved.state.contracts['5'].legs[2].items.future.ore,3)
    eq(saved.state.listings['1'].give.immediate.wood,1)
    f:card('original','wood','Blue');r.recover('Red');f:advance(4)
    eq(r.snapshot().Red.wood,1);eq(#f:view(r).listings,1)
    eq(f.env.JSON.decode(r.save('{}')).capcat_exchange.pending,nil)
end)

test('unknown versions block safely and retain the original exchange payload on save',function()
    for _,version in ipairs({3,99}) do
        local f=fixture();local payload={schemaVersion=version,state={schemaVersion=version==3 and 99 or version,important='debt'},pending={important='original'}}
        local r=f:runtime(f.env.JSON.encode({legacy=42,capcat_exchange=payload}))
        eq(r.dispatch('Red',{type='post'}).error,'recovery_required')
        local saved=f.env.JSON.decode(r.save(f.env.JSON.encode({legacy=42})))
        eq(saved.legacy,42);eq(saved.capcat_exchange.schemaVersion,version)
        eq(saved.capcat_exchange.state.important,'debt');eq(saved.capcat_exchange.pending.important,'original')
    end
end)

print(string.format('%d component runtime tests, %d failures',tests,failures))
if failures>0 then os.exit(1) end
