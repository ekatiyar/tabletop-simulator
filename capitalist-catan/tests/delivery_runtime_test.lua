local Exchange=dofile('exchange.lua')
local Runtime=dofile('runtime.lua')
local makeFixture=dofile('tests/fake_tts.lua')
local tests,failures=0,0
local function eq(a,b) if a~=b then error('expected '..tostring(b)..', got '..tostring(a),2) end end
local function test(name,body)
    tests=tests+1;local ok,err=pcall(body)
    if ok then print('PASS '..name) else failures=failures+1;print('FAIL '..name..': '..tostring(err)) end
end
local function fixture() local f=makeFixture(Exchange,Runtime);f.nativeDeal=true;return f end
local function future(f,r,count)
    local posted=r.dispatch('Orange',{type='post',kind='closed',give={immediate={},future={sheep=count}},receive={immediate={},future={}}})
    eq(posted.ok,true)
    local listing=f:view(r,'Orange').listings[1]
    eq(r.dispatch('White',{type='accept',listing=posted.id,revision=listing.revision}).ok,true)
    return f:view(r,'Orange').contracts[1].id
end
local function leg(f,r) return f:view(r,'Orange').contracts[1].legs[1] end
local function deliver(r,id) eq(r.dispatch('Orange',{type='deliver',contract=id,leg=1,available=true}).ok,true) end
local function owns(f,seat,object)
    local count=0
    for _,card in ipairs(f.hands[seat]) do if card==object then count=count+1 end end
    eq(count,1)
    for other,hand in pairs(f.hands) do
        if other~=seat then for _,card in ipairs(hand) do assert(card~=object,'card duplicated across hands') end end
    end
end

test('native hand deal requires interaction and separates registration from rest',function()
    local f=fixture();local c=f:card('native','sheep','Orange')
    c.interactable=false;c.deal(1,'White');f:advance(1);eq(#f.hands.White,0)
    c.setPosition({0,1,0});c.interactable=true;c.deal(1,'White');f:advance(0.4);owns(f,'White',c)
    local moving=c.getPosition().x;f:advance(0.1);assert(c.getPosition().x~=moving)
    c.setLock(true);local stopped=c.getPosition().x;f:advance(1);eq(c.getPosition().x,stopped)
end)

test('Orange delivers future sheep to White incrementally using original GUIDs',function()
    local f=fixture();local r=f:runtime();local id=future(f,r,2)
    local first=f:card('sheep1','sheep','Orange');deliver(r,id);f:advance(2)
    owns(f,'White',first);eq(leg(f,r).remaining.future.sheep,1);eq(#leg(f,r).deliveries,1)
    eq(first.interactable,true);eq(first.locked,false)
    local second=f:card('sheep2','sheep','Orange');deliver(r,id);f:advance(2)
    owns(f,'White',first);owns(f,'White',second);eq(leg(f,r).remaining.future.sheep,nil);eq(#leg(f,r).deliveries,2)
    eq(f.objects.sheep1,first);eq(f.objects.sheep2,second)
    for _,attempt in ipairs(f.dealAttempts) do eq(attempt.interactable,true);eq(attempt.locked,false) end
end)

test('native two-sided spot swap conserves both exact cards',function()
    local f=fixture();local a=f:card('wood','wood','Red');local b=f:card('sheep','sheep','Blue');local r=f:runtime()
    local id=f:post(r,{wood=1},{sheep=1});eq(f:accept(r,id).ok,true)
    eq(#f:view(r).contracts,0);f:advance(3)
    eq(#f:view(r).contracts,1);owns(f,'Blue',a);owns(f,'Red',b)
    eq(f.objects.wood,a);eq(f.objects.sheep,b);eq(a.interactable,true);eq(b.interactable,true)
    eq(a.locked,false);eq(b.locked,false)
end)

test('source registry invalidation after our locks cannot abort a two-sided swap',function()
    local f=fixture();f.invalidateHandOnLock=true
    local wood=f:card('orangeWood','wood','Orange');local sheep=f:card('whiteSheep','sheep','White')
    local r=f:runtime()
    local posted=r.dispatch('Orange',{type='post',kind='closed',give={immediate={wood=1},future={}},receive={immediate={sheep=1},future={}}})
    eq(posted.ok,true)
    local listing=f:view(r,'White').listings[1]
    eq(r.dispatch('White',{type='accept',listing=posted.id,revision=listing.revision}).ok,true)
    f:advance(0.02)
    local invalidated=false
    for _,guid in ipairs(f.sourceInvalidations) do if guid=='whiteSheep' then invalidated=true end end
    eq(invalidated,true);eq(#f.hands.White,0);eq(sheep.getPosition().x,f.handTransforms.White.position.x)
    f:advance(3)
    eq(#f:view(r,'Orange').contracts,1);owns(f,'White',wood);owns(f,'Orange',sheep)
    eq(#f.dealAttempts,2);eq(wood.interactable,true);eq(sheep.interactable,true)
    eq(wood.locked,false);eq(sheep.locked,false)
end)

test('transient hand membership while moving cannot commit a future delivery',function()
    local f=fixture();f.handTransforms.White.position={x=12,y=6,z=0}
    local r=f:runtime();local id=future(f,r,1)
    local c=f:card('moving','sheep','Orange');f.dealOptions.moving={register=0.1,transientUntil=0.25,settle=0.8}
    deliver(r,id);f:advance(0.2)
    eq(#leg(f,r).deliveries,0);eq(leg(f,r).remaining.future.sheep,1)
    f:advance(0.35);eq(#leg(f,r).deliveries,0)
    eq(c.locked,false);eq(c.interactable,true)
    f:advance(1);owns(f,'White',c);eq(#leg(f,r).deliveries,1)
end)

test('rollback cancels old native deal and retry pays the same obligation once',function()
    local f=fixture();local r=f:runtime();local id=future(f,r,1)
    local c=f:card('retry','sheep','Orange');f.dealOptions.retry={register=4,settle=4}
    deliver(r,id);f:advance(0.2);f.dealOptions.retry=nil
    f:advance(5)
    owns(f,'Orange',c);eq(leg(f,r).remaining.future.sheep,1);eq(#leg(f,r).deliveries,0)
    eq(f.objects.retry,c);eq(c.interactable,true);eq(c.locked,false);eq(c.use_hands,true)
    deliver(r,id);f:advance(2)
    owns(f,'White',c);eq(#leg(f,r).deliveries,1);eq(leg(f,r).remaining.future.sheep,nil)
end)

test('native delivery temporarily enables interaction and restores original flags',function()
    local f=fixture();local r=f:runtime();local id=future(f,r,1)
    local c=f:card('disabled','sheep','Orange');c.interactable=false;c.setLock(true)
    deliver(r,id);f:advance(2)
    owns(f,'White',c);eq(#leg(f,r).deliveries,1)
    eq(c.interactable,false);eq(c.locked,true)
    eq(f.dealAttempts[1].interactable,true);eq(f.dealAttempts[1].locked,false)
end)

test('action guard protects journal card and container and permits unrelated cards',function()
    local f=fixture();f.extractDelay=0.5
    f:card('first','wood','Red')
    local selected=f:card('selected','wood');local unrelated=f:card('unrelated','ore','Orange')
    local deck=f:deck('deck',{selected,f:card('remainder','sheep'),f:card('extra','brick')},'Red')
    f:card('payment','sheep','Blue');local r=f:runtime()
    local id=f:post(r,{wood=2},{sheep=1});eq(f:accept(r,id).ok,true)
    eq(r.allowAction({selected}),false);eq(r.allowAction({deck}),false)
    eq(r.allowAction({unrelated}),true);eq(r.allowAction({unrelated,selected}),false);eq(r.allowAction({}),true)
    f:advance(0.7);eq(r.allowAction({selected}),false);eq(r.allowAction({deck}),false)
    f:advance(3);eq(r.allowAction({selected}),true);eq(r.allowAction({deck}),true)
end)

print(string.format('%d delivery runtime tests, %d failures',tests,failures));if failures>0 then os.exit(1) end
