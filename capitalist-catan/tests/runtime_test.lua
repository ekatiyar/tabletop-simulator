local Exchange = dofile('exchange.lua')
local Runtime = dofile('runtime.lua')
local Market = dofile('market.lua')
local tests, failures = 0, 0
local function eq(a,b) if a ~= b then error('expected '..tostring(b)..', got '..tostring(a),2) end end
local function test(name, body)
    tests=tests+1; local ok,err=pcall(body)
    if ok then print('PASS '..name) else failures=failures+1; print('FAIL '..name..': '..tostring(err)) end
end
local makeFixture=dofile('tests/fake_tts.lua')
local function fixture() return makeFixture(Exchange,Runtime) end
local function basket(items,timing)
    local result={immediate={},future={}};result[timing]=items;return result
end
local function emptyBasket(items) return next(items.immediate)==nil and next(items.future)==nil end

local function buttonAttributes(f,tooltip)
    for attrs in f.xml:gmatch('<Button ([^>]*)>') do
        if attrs:find('tooltip="'..tooltip..'"',1,true) then return attrs end
    end
    error('button not found: '..tooltip)
end

test('snapshot reads single cards and mixed deck metadata, excludes unrelated objects',function()
    local f=fixture();f:card('a','wood','Red');f:deck('d',{f:card('b','sheep'),f:card('c','ore'),f:card('e','Coins')},'Red')
    f:card('outside','wood');local r=f:runtime();local inv=r.snapshot()
    eq(inv.Red.wood,1);eq(inv.Red.sheep,1);eq(inv.Red.ore,1);eq(inv.Red.gold,nil);eq(inv.Red.Coins,nil)
end)

test('two-sided swap commits only after all receipt checks and serializes clicks',function()
    local f=fixture();local a=f:card('a','wood','Red');local b=f:card('b','sheep','Blue');local r=f:runtime()
    local id=f:post(r,{wood=1},{sheep=1});eq(f:accept(r,id).ok,true)
    eq(#f:view(r).contracts,0);eq(a.interactable,false);eq(b.interactable,false)
    eq(f:accept(r,id).error,'busy');f:advance(3)
    eq(#f:view(r).contracts,1);eq(r.snapshot().Red.sheep,1);eq(r.snapshot().Blue.wood,1)
    eq(a.interactable,true);eq(b.interactable,true)
end)

test('mixed deck extraction handles delayed callbacks and penultimate remainder',function()
    local f=fixture();f.extractDelay=0.2
    f:deck('d',{f:card('a','wood'),f:card('b','wood')},'Red');f:card('c','ore','Blue')
    local r=f:runtime();local id=f:post(r,{wood=2},{ore=1});f:accept(r,id);f:advance(4)
    eq(#f:view(r).contracts,1);eq(r.snapshot().Blue.wood,2);eq(r.snapshot().Red.ore,1)
end)

test('selected extracted card cannot be moved before the spawn callback',function()
    local f=fixture();f.extractDelay=1;local card=f:card('a','wood')
    f:deck('d',{card,f:card('other','ore')},'Red');f:card('b','sheep','Blue')
    local r=f:runtime();local id=f:post(r,{wood=1},{sheep=1});f:accept(r,id)
    eq(card.interactable,false);f:advance(4);eq(#f:view(r).contracts,1);eq(card.interactable,true)
end)

test('failed delivery rolls all surviving cards back without committing one side',function()
    local f=fixture();f:card('a','wood','Red');f:card('b','sheep','Blue');local r=f:runtime()
    local id=f:post(r,{wood=1},{sheep=1});f.failDeal.a=true;f:accept(r,id)
    f:advance(7);f.failDeal.a=nil;r.recover('Red');f:advance(4)
    eq(#f:view(r).contracts,0);eq(r.snapshot().Red.wood,1);eq(r.snapshot().Blue.sheep,1)
    eq(#f:view(r).listings,1)
end)

test('missing card blocks mutations until restored and recovery succeeds',function()
    local f=fixture();f:card('a','wood','Red');f:card('b','sheep','Blue');local r=f:runtime()
    local id=f:post(r,{wood=1},{sheep=1});f:accept(r,id);f.objects.a=nil;f:advance(7)
    eq(r.dispatch('Red',{type='post'}).error,'recovery_required')
    eq(#f:view(r).contracts,0);f:card('a','wood');r.recover('Red');f:advance(4)
    eq(r.snapshot().Red.wood,1);eq(r.snapshot().Blue.sheep,1)
end)

test('reload during settlement rolls journal back and never replays contract',function()
    local f=fixture();f.extractDelay=1;f:deck('d',{f:card('a','wood'),f:card('other','ore')},'Red');f:card('b','sheep','Blue')
    local r=f:runtime();local id=f:post(r,{wood=1},{sheep=1});f:accept(r,id)
    f:advance(1.04)
    local saved=r.save(f.env.JSON.encode({legacy=42}));r.load(saved);f:advance(4)
    local loaded=r
    eq(#f:view(loaded).contracts,0);eq(loaded.snapshot().Red.wood,1);eq(loaded.snapshot().Blue.sheep,1)
    eq(f.env.JSON.decode(loaded.save(f.env.JSON.encode({legacy=42}))).legacy,42)
end)

test('fresh reset invalidates delayed transfer callbacks and clears exchange data',function()
    local f=fixture();f.extractDelay=1;f:deck('d',{f:card('a','wood'),f:card('other','ore')},'Red');f:card('b','sheep','Blue')
    local r=f:runtime();local id=f:post(r,{wood=1},{sheep=1});f:accept(r,id);r.reset();f:advance(4)
    eq(#f:view(r).contracts,0);eq(#f:view(r).listings,0)
    eq(r.snapshot().Blue.wood,nil)
end)

test('periodic reconciliation notices manual card changes and excludes busy staging',function()
    local f=fixture();f:card('a','wood','Red');f:card('b','sheep','Blue');local r=f:runtime()
    local id=f:post(r,{wood=1},{sheep=1});f.hands.Red={};f:advance(2);eq(#f:view(r).listings,0)
    f.hands.Red={f.objects.a};id=f:post(r,{wood=1},{sheep=1});f:accept(r,id);f:advance(4)
    eq(#f:view(r).contracts,1)
end)

test('UI is per-seat, rejects forged ownership and preserves independent drafts',function()
    local f=fixture();local r=f:runtime();r.click({color='Red'},nil,'capcat_Red_toggle')
    eq(f.xml:find('visibility="Red"',1,true)~=nil,true)
    f:click(r,'Red','New trade')
    local slot=f:add(r,'Red','give','wood',4,'immediate')
    local attrs=buttonAttributes(f,'Increase Wood · Offer')
    local forged=assert(attrs:match('onClick="([^"]*)"'));f.env[forged]({color='Blue'},nil)
    r.click({color='Blue'},nil,'capcat_Blue_toggle');eq(f.xml:find('text="4"',1,true)~=nil,true)
    eq(f.xml:find('text="99"',1,true),nil)
end)

test('rollback extraction timeout blocks safely and ignores its late callback',function()
    local f=fixture();f.extractDelay=100
    f:deck('d',{f:card('a','wood'),f:card('other','ore')},'Red')
    local r=f:runtime(f.env.JSON.encode({capcat_exchange={schemaVersion=3,
        state=Exchange.propose(nil,nil,{type='reset'},{}),
        pending={phase='staging',actor='Red',cards={{guid='a',from='Blue',to='Red',item='wood'}},locks={}}}}))
    f:advance(20)
    eq(r.dispatch('Red',{type='post'}).error,'recovery_required')
    f:advance(100)
    eq(r.snapshot().Blue.wood,nil)
    r.recover('Red');f:advance(4);eq(r.snapshot().Blue.wood,1)
end)

test('ordinary save load preserves futures, deliveries and original save fields',function()
    local f=fixture();f:card('wood','wood','Red')
    local r=f:runtime()
    local id=f:post(r,{wood=1},{ore=2},'future','future');f:accept(r,id)
    local contract=f:view(r).contracts[1]
    r.dispatch('Red',{type='deliver',contract=contract.id,leg=1,available=true})
    f:advance(4)
    local saved=r.save(f.env.JSON.encode({legacy='preserved'}))
    local loaded=f:runtime(saved)
    eq(f:view(loaded).contracts[1].legs[1].remaining.future.wood,nil)
    eq(f:view(loaded).contracts[1].legs[2].remaining.future.ore,2)
    eq(f:view(loaded,'Blue').contracts[1].legs[1].deliveries[1].items.future.wood,1)
    eq(f.env.JSON.decode(saved).legacy,'preserved')
end)

test('screen controls can publish and accept a closed future trade',function()
    local f=fixture();local r=f:runtime()
    r.click({color='Red'},nil,'capcat_Red_toggle');f:click(r,'Red','New trade')
    f:add(r,'Red','give','wood',2,'future')
    f:add(r,'Red','receive','sheep',3,'future')
    f:click(r,'Red','Post')
    eq(f:view(r).listings[1].give.future.wood,2)
    r.click({color='Blue'},nil,'capcat_Blue_toggle');f:invoke(r,'Blue','capcat_Blue_book_closed_row_1');f:click(r,'Blue','Accept')
    eq(#f:view(r).contracts,1);eq(#f:view(r).listings,0)
    f:click(r,'Blue','Ledger');eq(f.xml:find('Pending',1,true)~=nil,true)
end)

test('screen controls publish a request for future sheep with nothing offered',function()
    local f=fixture();local r=f:runtime()
    r.click({color='Red'},nil,'capcat_Red_toggle');f:click(r,'Red','New trade')
    f:add(r,'Red','receive','sheep',1,'future')
    f:click(r,'Red','Post')
    eq(#f:view(r).listings,1);eq(emptyBasket(f:view(r).listings[1].give),true)
    f:click(r,'Red','My activity');eq(f.xml:find('Nothing',1,true)~=nil,true)
    r.click({color='Blue'},nil,'capcat_Blue_toggle');f:invoke(r,'Blue','capcat_Blue_book_closed_row_1');f:click(r,'Blue','Accept')
    eq(#f:view(r).contracts,1);eq(#f:view(r).listings,0)
    f:click(r,'Blue','Ledger');f:click(r,'Blue','Details');eq(f.xml:find('Nothing',1,true)~=nil,true)
    eq(#f:view(r).contracts[1].legs[1].deliveries,0)
    local saved=r.save('{}');r=f:runtime(saved)
    eq(f:view(r).contracts[1].legs[2].remaining.future.sheep,1)
    f:card('gift','sheep','Blue');f:advance(2)
    local contract=f:view(r).contracts[1]
    eq(r.dispatch('Blue',{type='deliver',contract=contract.id,leg=2,available=true}).ok,true)
    f:advance(4);eq(r.snapshot().Red.sheep,1)
    eq(emptyBasket(f:view(r).contracts[1].legs[2].remaining),true)
end)

test('screen controls submit a zero-payment bid and accept a physical gift',function()
    local f=fixture();f:card('gift','wood','Red');local r=f:runtime()
    r.dispatch('Red',{type='post',kind='open_sell',bundle=basket({wood=1},'immediate')})
    r.click({color='Blue'},nil,'capcat_Blue_toggle');f:invoke(r,'Blue','capcat_Blue_book_sells_row_1');f:click(r,'Blue','Bid')
    f:click(r,'Blue','Bid');eq(#f:view(r).bids,1)
    eq(emptyBasket(f:view(r).bids[1].consideration),true)
    r.click({color='Red'},nil,'capcat_Red_toggle');f:click(r,'Red','My activity')
    eq(f.xml:find('Nothing',1,true)~=nil,true)
    f:click(r,'Red','Accept bid');f:advance(4)
    eq(r.snapshot().Blue.wood,1);eq(#f:view(r).contracts,1)
end)

test('screen controls can bid a subset and publisher can accept it',function()
    local f=fixture();local r=f:runtime()
    r.dispatch('Red',{type='post',kind='open_sell',bundle=basket({wood=5},'future')})
    r.click({color='Blue'},nil,'capcat_Blue_toggle');f:invoke(r,'Blue','capcat_Blue_book_sells_row_1');f:click(r,'Blue','Bid')
    f:change(r,'Blue','Wood · Receive',-3)
    f:add(r,'Blue','receive','sheep',1,'future')
    f:click(r,'Blue','Bid')
    eq(#f:view(r).bids,1)
    r.click({color='Red'},nil,'capcat_Red_toggle');f:click(r,'Red','My activity');f:click(r,'Red','Accept bid')
    eq(f:view(r).listings[1].bundle.future.wood,3);eq(#f:view(r).contracts,1)
end)

test('scenario cleanup also removes the card from a delayed obsolete extraction',function()
    local f=fixture();f.extractDelay=1
    f:deck('d',{f:card('a','wood'),f:card('other','ore')},'Red');f:card('b','sheep','Blue')
    local r=f:runtime();local id=f:post(r,{wood=1},{sheep=1});f:accept(r,id)
    r.reset()
    local visible={};for _,o in pairs(f.objects) do visible[#visible+1]=o end
    for _,o in ipairs(visible) do if o.tag=='Card' or o.tag=='Deck' then o.destruct() end end
    f:advance(2)
    eq(f.objects.a,nil);eq(#f:view(r).contracts,0);eq(#f:view(r).listings,0)
    eq(r.snapshot().Blue.wood,nil)
end)

test('loading waits for physical hand cards to register before reconciling saved offers',function()
    local f=fixture();local card=f:card('a','wood','Red');local r=f:runtime()
    f:post(r,{wood=1},{ore=1});local saved=r.save('{}');r.reset();f.hands.Red={}
    local loaded=Runtime(Exchange,Market,f.env,'')
    f.env.Wait.time(function() f.hands.Red={card} end,4)
    loaded.load(saved);f:advance(3)
    eq(#f:view(loaded).listings,1);eq(loaded.dispatch('Red',{type='post'}).error,'loading')
    f:advance(2);eq(loaded.snapshot().Red.wood,1);eq(#f:view(loaded).listings,1)
    card.setPosition({0,1,0});f:advance(2);eq(#f:view(loaded).listings,0)
end)

test('loading waits for resource spawning even when the hand already reports its cards',function()
    local f=fixture();local card=f:card('a','wood','Red');card.spawning=true
    local r=Runtime(Exchange,Market,f.env,'');r.load('');f:advance(4)
    eq(r.dispatch('Red',{type='post'}).error,'loading')
    card.spawning=false;f:advance(1)
    eq(r.dispatch('Red',{type='post',kind='open_sell',bundle=basket({wood=1},'immediate')}).ok,true)
end)

test('hand restoration checks mixed decks and rotated primary hand bounds',function()
    local f=fixture();local deck=f:deck('d',{f:card('a','wood'),f:card('b','Coins')},'Red')
    local r=f:runtime();f:post(r,{wood=1},{ore=1});local saved=r.save('{}');r.reset();f.hands.Red={}
    local transform=f.handTransforms.Red
    transform.right={x=0,y=0,z=-1};transform.forward={x=1,y=0,z=0};transform.scale={x=8,y=4,z=2}
    deck.position={x=transform.position.x+0.5,y=transform.position.y,z=transform.position.z+3}
    r.load(saved);f:advance(4)
    eq(#f:view(r).listings,1);eq(r.dispatch('Red',{type='post'}).error,'loading')
    f.hands.Red={deck};f:advance(1);eq(#f:view(r).listings,1)
    eq(r.dispatch('Red',{type='post',kind='open_sell',bundle=basket({wood=1},'immediate')}).ok,true)
end)

test('hand restoration waits for custom resource loading and then enables actions',function()
    local f=fixture();local card=f:card('a','wood','Red');card.loading_custom=true
    local r=Runtime(Exchange,Market,f.env,'');r.load('');f:advance(4)
    eq(r.dispatch('Red',{type='post'}).error,'loading')
    card.loading_custom=false;f:advance(1)
    eq(r.dispatch('Red',{type='post',kind='open_sell',bundle=basket({wood=1},'immediate')}).ok,true)
end)

test('failed reconciliation preserves the last committed state instead of erasing it',function()
    local failRefresh=false
    local engine={view=Exchange.view,restore=Exchange.restore,propose=function(state,actor,command,inventory)
        if failRefresh and command.type=='reconcile' then return nil,{}, {ok=false,error='injected_refresh_failure'} end
        return Exchange.propose(state,actor,command,inventory)
    end}
    local f=makeFixture(engine,Runtime);local r=f:runtime()
    r.dispatch('Red',{type='post',kind='open_buy',bundle=basket({brick=1},'immediate')})
    failRefresh=true;r.changed();f:advance(2)
    eq(#f:view(r).listings,1)
    eq(f.env.JSON.decode(r.save('{}')).capcat_exchange.state.schemaVersion,3)
end)

test('exchange controls are draggable below the player list and UI updates keep their transforms',function()
    local f=fixture();local mounts=0;local setXml=f.env.UI.setXml
    f.env.UI.setXml=function(xml) mounts=mounts+1;setXml(xml) end
    local r=f:runtime();r.click({color='Red'},nil,'capcat_Red_toggle')
    f:click(r,'Red','New trade');f:click(r,'Red','Market')
    eq(mounts,1)
    local first=assert(f.xml:find('<Button id="capcat_Red_toggle"',1,true))
    local launcher=f.xml:sub(first,assert(f.xml:find('>',first,true)))
    eq(launcher:find('allowDragging="true"',1,true)~=nil,true)
    eq(launcher:find('returnToOriginalPositionWhenReleased="false"',1,true)~=nil,true)
    eq(launcher:find('offsetXY="-80 -170"',1,true)~=nil,true)
end)

test('one-brick open buy remains visible to both seats after refresh and navigation',function()
    local f=fixture();local r=f:runtime()
    r.click({color='Red'},nil,'capcat_Red_toggle');f:click(r,'Red','New trade');f:click(r,'Red','Open buy')
    f:add(r,'Red','give','brick',1,'immediate');f:click(r,'Red','Post')
    f:advance(2);f:click(r,'Red','My activity')
    eq(#f:view(r).listings,1);eq(f:view(r).listings[1].bundle.immediate.brick,1)
    eq(f.xml:find('1 brick',1,true)~=nil,true)
    r.click({color='Blue'},nil,'capcat_Blue_toggle');eq(#f:view(r,'Blue').listings,1)
    f:click(r,'Red','My activity');eq(f.xml:find('1 brick',1,true)~=nil,true)
    f:click(r,'Red','Ledger');eq(#f:view(r).contracts,0)
    f:click(r,'Red','New trade');f:click(r,'Red','Post');eq(#f:view(r).listings,1)
    eq(f:attribute('capcat_Red_edit_give_slot_1','active'),'false')
end)

test('stale retained-control callbacks cannot accept a revised bid',function()
    local f=fixture();local r=f:runtime()
    local posted=r.dispatch('Red',{type='post',kind='open_sell',bundle=basket({wood=5},'future')})
    local listing=f:view(r).listings[1]
    r.dispatch('Blue',{type='bid',listing=posted.id,revision=listing.revision,fixed=basket({wood=1},'future'),consideration=basket({sheep=1},'future')})
    r.click({color='Red'},nil,'capcat_Red_toggle');f:click(r,'Red','My activity')
    local old=nil
    for attrs in f.xml:gmatch('<Button ([^>]*)>') do
        if attrs:find('tooltip="Accept bid"',1,true) and attrs:find('active="true"',1,true) then old=f.env[attrs:match('onClick="([^"]+)"')];break end
    end
    eq(type(old),'function')
    r.dispatch('Blue',{type='bid',listing=posted.id,revision=listing.revision,fixed=basket({wood=2},'future'),consideration=basket({sheep=3},'future')})
    old({color='Red'},nil);eq(#f:view(r).contracts,0)
    f:click(r,'Red','Accept bid');eq(#f:view(r).contracts,1)
    eq(f:view(r).contracts[1].legs[1].items.future.wood,2)
end)

test('ledger keeps original accepted bundles visible after immediate trades are paid',function()
    local f=fixture();f:card('a','wood','Red');f:card('b','sheep','Blue');local r=f:runtime()
    local id=f:post(r,{wood=1},{sheep=1});f:accept(r,id);f:advance(3)
    r.click({color='Red'},nil,'capcat_Red_toggle');f:click(r,'Red','Ledger');f:click(r,'Red','Completed');f:click(r,'Red','Details')
    eq(f.xml:find('1 wood Now',1,true)~=nil,true)
    eq(f.xml:find('1 sheep Now',1,true)~=nil,true)
end)

test('navigation and action controls keep compact fixed dimensions on every tab',function()
    local f=fixture();local r=f:runtime();r.click({color='Red'},nil,'capcat_Red_toggle')
    for _,label in ipairs({'Market','My activity','Ledger','New trade','Market'}) do
        f:click(r,'Red',label)
        local nav=assert(f.xml:match('<HorizontalLayout id="capcat_Red_tabs"([^>]*)>'))
        eq(nav:find('minHeight="26"',1,true)~=nil,true)
        eq(nav:find('flexibleHeight="0"',1,true)~=nil,true)
        eq(nav:find('childForceExpandWidth="false"',1,true)~=nil,true)
        local close=assert(f.xml:match('<Button id="capcat_Red_close"([^>]*)>'))
        eq(close:find('preferredWidth="26"',1,true)~=nil,true)
        eq(close:find('preferredHeight="26"',1,true)~=nil,true)
    end
end)

test('market paginates four open orders and keeps resource filters independent per seat',function()
    local f=fixture();local r=f:runtime()
    for i=1,6 do r.dispatch('Red',{type='post',kind='open_buy',bundle=basket({brick=i},'future')}) end
    r.dispatch('Blue',{type='post',kind='open_sell',bundle=basket({ore=2},'future')})
    r.click({color='Green'},nil,'capcat_Green_toggle')
    eq(f:attribute('capcat_Green_book_buys_page','text'),'1 / 2')
    eq(f:attribute('capcat_Green_book_buys_row_4','tooltip'):find('4 brick Future',1,true)~=nil,true)
    f:invoke(r,'Green','capcat_Green_book_buys_next')
    eq(f:attribute('capcat_Green_book_buys_row_2','tooltip'):find('6 brick Future',1,true)~=nil,true)
    f:invoke(r,'Green','capcat_Green_market_resource','5')
    eq(f:attribute('capcat_Green_book_buys_label','text'),'Buys · 0')
    eq(f:attribute('capcat_Green_book_sells_label','text'),'Sells · 1')
    r.click({color='Blue'},nil,'capcat_Blue_toggle')
    eq(f:attribute('capcat_Blue_market_resource','value'),'0')
    eq(f:attribute('capcat_Blue_book_buys_label','text'),'Buys · 6')
    eq(f:attribute('capcat_Blue_book_sells_label','text'),'Sells · 1')
    f:invoke(r,'Green','capcat_Green_market_resource','2')
    eq(f:attribute('capcat_Green_book_buys_label','text'),'Buys · 6')
    eq(f:attribute('capcat_Green_book_sells_label','text'),'Sells · 0')
    eq(#f:view(r).listings,7)
end)

test('quantity controls edit bundles without text input and preserve amounts across tabs',function()
    local f=fixture()
    local r=f:runtime();r.click({color='Red'},nil,'capcat_Red_toggle');f:click(r,'Red','New trade')
    eq(f.xml:find('<InputField',1,true),nil)
    local slot=f:add(r,'Red','give','wood',0,'future')
    local click=assert(f.env[f:attribute(slot..'_plus','onClick')])
    click({color='Red'},nil);click({color='Red'},nil)
    f:add(r,'Red','receive','brick',3,'future')
    f:change(r,'Red','Wood · Offer',-2)
    eq(f:attribute(slot..'_minus','interactable'),'false')
    f:change(r,'Red','Wood · Offer',2)
    f:click(r,'Red','Market');f:click(r,'Red','New trade')
    eq(f.xml:find('text="2"',1,true)~=nil,true);eq(f.xml:find('text="3"',1,true)~=nil,true)
    f:click(r,'Red','Post')
    local listing=f:view(r).listings[1];eq(listing.give.future.wood,2);eq(listing.receive.future.brick,3)
end)

print(string.format('%d runtime tests, %d failures',tests,failures));if failures>0 then os.exit(1) end
