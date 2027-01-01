local Exchange=dofile('exchange.lua')
local Market=dofile('market.lua')
local Runtime=dofile('runtime.lua')
local makeFixture=dofile('tests/fake_tts.lua')
local tests,failures=0,0
local function eq(a,b) assert(a==b,'expected '..tostring(b)..', got '..tostring(a)) end
local function test(name,body)
    tests=tests+1;local ok,err=pcall(body)
    if ok then print('PASS '..name) else failures=failures+1;print('FAIL '..name..': '..tostring(err)) end
end
local function basket(now,future) return {immediate=now or {},future=future or {}} end
local function open(f,r,seat,tab)
    r.click({color=seat},nil,'capcat_'..seat..'_toggle');if tab then f:click(r,seat,tab) end
end
local function prefix(seat,side,slot) return 'capcat_'..seat..'_edit_'..side..'_slot_'..slot..'_' end
local function invoke(f,r,seat,id,value)
    local name=f:attribute(id,value~=nil and 'onValueChanged' or 'onClick');assert(name,'callback missing '..id)
    name=name:gsub('%(selectedIndex%)','');f.env[name]({color=seat},value,id)
end
local function visibleText(f,seat,phrase)
    for row=1,24 do for cell=1,6 do
        local id='capcat_'..seat..'_r'..row..'c'..cell..'Text'
        if f:attribute(id,'active')=='true' then
            local value=f:attribute(id,'text') or ''
            if value:find(phrase,1,true) then return id,value end
        end
    end end
end
local function add(f,r,side,item,amount,when,seat)
    seat=seat or 'Red';invoke(f,r,seat,'capcat_'..seat..'_edit_'..side..'_add')
    local slot=1
    for i=1,12 do if f:attribute('capcat_'..seat..'_edit_'..side..'_slot_'..i,'active')=='true' then slot=i end end
    local p=prefix(seat,side,slot)
    local index={wood=0,brick=1,sheep=2,wheat=3,ore=4}
    invoke(f,r,seat,p..'resource',tostring(index[item]))
    for _=1,math.abs(amount-1) do invoke(f,r,seat,p..(amount>1 and 'plus' or 'minus')) end
    if when=='future' then invoke(f,r,seat,p..'when') end
    return p
end

test('component rows select resource quantity and timing and merge only at submission',function()
    local f=makeFixture(Exchange,Runtime);local r=f:runtime();open(f,r,'Red','New trade')
    eq(f:attribute('capcat_Red_edit_give_slot_1','active'),'false')
    add(f,r,'give','wood',2,'future');add(f,r,'give','wood',3,'future');add(f,r,'give','wood',1,'immediate')
    add(f,r,'receive','ore',4,'future')
    eq(f:attribute('capcat_Red_edit_give_slot_3','active'),'true')
    f:card('wood','wood','Red');f:click(r,'Red','Post')
    local l=f:view(r).listings[1];assert(l);eq(l.give.future.wood,5);eq(l.give.immediate.wood,1);eq(l.receive.future.ore,4)
end)

test('row callbacks remain stable across repeated clicks but cannot edit a removed or other seat row',function()
    local f=makeFixture(Exchange,Runtime);local r=f:runtime();open(f,r,'Red','New trade')
    local p=add(f,r,'give','ore',1,'future');local name=f:attribute(p..'plus','onClick');local click=f.env[name]
    click({color='Red'},nil);click({color='Red'},nil);eq(f:attribute(p..'count','text'),'3')
    click({color='Blue'},nil);eq(f:attribute(p..'count','text'),'3')
    invoke(f,r,'Red',p..'remove');local replacement=add(f,r,'give','sheep',1,'future')
    click({color='Red'},nil);eq(f:attribute(replacement..'count','text'),'1')
end)

test('empty side and zero rows work, both empty remains invalid, and drafts survive tabs',function()
    local f=makeFixture(Exchange,Runtime);local r=f:runtime();open(f,r,'Red','New trade')
    f:click(r,'Red','Post');eq(#f:view(r).listings,0)
    add(f,r,'give','wood',0,'immediate');add(f,r,'receive','sheep',2,'future')
    f:click(r,'Red','Market');f:click(r,'Red','New trade');f:click(r,'Red','Post')
    local l=f:view(r).listings[1];assert(l);eq(next(l.give.immediate),nil);eq(l.receive.future.sheep,2)
end)

test('component sides scroll all twelve pairs and accept more draft rows without remounting',function()
    local f=makeFixture(Exchange,Runtime);local mounts=0;local setter=f.env.UI.setXml
    f.env.UI.setXml=function(xml) mounts=mounts+1;setter(xml) end
    local r=f:runtime();open(f,r,'Red','New trade')
    for i=1,14 do add(f,r,'give','wood',1,'future') end
    eq(mounts,1);eq(f:attribute('capcat_Red_edit_give_page','text'),'2 / 2')
    eq(f:attribute('capcat_Red_edit_give_scroll','vertical'),'true')
    f:click(r,'Red','Post');eq(f:view(r).listings[1].give.future.wood,14)
end)

test('mixed fixed bid terms are locked while amounts and consideration stay editable',function()
    local f=makeFixture(Exchange,Runtime);f:card('wood1','wood','Red');f:card('wood2','wood','Red');local r=f:runtime()
    local posted=r.dispatch('Red',{type='post',kind='open_sell',bundle=basket({wood=2},{wood=3})});eq(posted.ok,true)
    open(f,r,'Blue');invoke(f,r,'Blue','capcat_Blue_book_sells_row_1');f:click(r,'Blue','Bid')
    local p=prefix('Blue','give',1);eq(f:attribute(p..'resource','interactable'),'false');eq(f:attribute(p..'when','interactable'),'false')
    invoke(f,r,'Blue',p..'resource','5');invoke(f,r,'Blue',p..'when');invoke(f,r,'Blue',p..'remove')
    invoke(f,r,'Blue','capcat_Blue_edit_give_add');eq(f:attribute('capcat_Blue_edit_give_slot_3','active'),'false')
    invoke(f,r,'Blue',p..'minus');invoke(f,r,'Blue',prefix('Blue','give',2)..'minus')
    add(f,r,'receive','ore',1,'future','Blue');f:click(r,'Blue','Bid')
    local b=f:view(r,'Blue').bids[1];assert(b);eq(b.fixed.immediate.wood,1);eq(b.fixed.future.wood,2)
    eq(b.fixed.immediate.ore,nil);eq(b.consideration.future.ore,1)
end)

test('market keeps per-seat filters sizes and position with no-data states',function()
    local f=makeFixture(Exchange,Runtime);local r=f:runtime();open(f,r,'Red')
    f.env.UI.setAttribute('capcat_Red_window','offsetXY','111 -42')
    eq(f:attribute('capcat_Red_window','width'),'940');eq(f:attribute('capcat_Red_window','height'),'700')
    eq(f:attribute('capcat_Red_chart_message','text'),'No trades')
    f:click(r,'Red','Spot');f:click(r,'Red','Future');eq(f:attribute('capcat_Red_chart_message','text'),'Select Spot or Future')
    open(f,r,'Blue');eq(f:attribute('capcat_Blue_chart_message','text'),'No trades')
    f:click(r,'Red','Ledger');eq(f:attribute('capcat_Red_window','width'),'640');eq(f:attribute('capcat_Red_window','offsetXY'),'111 -42')
    f:click(r,'Red','Market');eq(f:attribute('capcat_Red_window','width'),'940');eq(f:attribute('capcat_Red_chart_message','text'),'Select Spot or Future')
end)

test('advanced projection receives public terms only and chart shows resource quantities and timing',function()
    local seen=0
    local market={project=function(public,options)
        seen=seen+1;eq(public.bids,nil);eq(public.gold,nil)
        for _,c in pairs(public.contracts) do for _,leg in ipairs(c.legs) do eq(leg.readiness,nil);eq(leg.remaining,nil);eq(leg.deliveries,nil) end end
        return Market.project(public,options)
    end}
    local f=makeFixture(Exchange,Runtime);local r=Runtime(Exchange,market,f.env,'');r.load('');f:advance(4)
    local id=f:post(r,{wood=2},{},'future','future');f:accept(r,id)
    local barter=f:post(r,{wood=1},{brick=2},'future','future');f:accept(r,barter)
    open(f,r,'Red');assert(seen>0)
    eq(f:attribute('capcat_Red_chart_point_1','active'),'true');eq(f:attribute('capcat_Red_chart_point_1','text'),'');eq(f:attribute('capcat_Red_chart_point_1_icon_wood','active'),'true')
    assert(f:attribute('capcat_Red_chart_point_1','tooltip'):find('Future',1,true))
    eq(f:attribute('capcat_Red_chart_point_2_future','active'),'true')
    eq(f:attribute('capcat_Red_chart_point_1_estimate','active'),'false')
    eq(f:attribute('capcat_Red_chart_point_2_estimate','active'),'true')
    assert(f:attribute('capcat_Red_chart_heading','text'):find('Implied gold per card',1,true))
    assert(f:attribute('capcat_Red_chart_point_2','tooltip'):find('2 brick Future',1,true))
    f:click(r,'Red','Future');eq(f:attribute('capcat_Red_chart_point_1','active'),'false')
end)

test('book sections page independently and closed rows require separate full acceptance',function()
    local f=makeFixture(Exchange,Runtime);local r=f:runtime()
    for i=1,6 do
        r.dispatch('Red',{type='post',kind='closed',give=basket(nil,{wood=i}),receive=basket(nil,{ore=i})})
        r.dispatch('Red',{type='post',kind='open_buy',bundle=basket(nil,{wood=i})})
        r.dispatch('Red',{type='post',kind='open_sell',bundle=basket(nil,{wood=i})})
    end
    open(f,r,'Blue')
    local buy=f:attribute('capcat_Blue_book_buys_row_1','tooltip')
    invoke(f,r,'Blue','capcat_Blue_book_closed_next');eq(f:attribute('capcat_Blue_book_closed_page','text'),'2 / 2')
    eq(f:attribute('capcat_Blue_book_buys_page','text'),'1 / 2');eq(f:attribute('capcat_Blue_book_sells_page','text'),'1 / 2')
    eq(f:attribute('capcat_Blue_book_buys_row_1','tooltip'),buy)
    invoke(f,r,'Blue','capcat_Blue_book_closed_row_1');eq(#f:view(r).contracts,0)
    eq(f:attribute('capcat_Blue_advanced','active'),'false');f:click(r,'Blue','Accept')
    eq(#f:view(r).contracts,1);eq(f:view(r).contracts[1].legs[1].items.future.wood,5)
end)

test('book callbacks retain revisions and cannot act for a different seat',function()
    local f=makeFixture(Exchange,Runtime);local r=f:runtime()
    local posted=r.dispatch('Red',{type='post',kind='open_sell',bundle=basket(nil,{wood=5})})
    local l=f:view(r).listings[1]
    r.dispatch('Green',{type='bid',listing=l.id,revision=l.revision,fixed=basket(nil,{wood=2}),consideration=basket()})
    open(f,r,'Blue')
    local id='capcat_Blue_book_sells_row_1';local name=f:attribute(id,'onClick');local old=f.env[name]
    old({color='White'},nil);eq(f:attribute('capcat_Blue_advanced','active'),'true')
    invoke(f,r,'Blue',id);eq(f:attribute('capcat_Blue_editor','active'),'false');f:click(r,'Blue','Bid')
    local b=f:view(r,'Red').bids[1]
    r.dispatch('Red',{type='accept',listing=posted.id,revision=l.revision,bid=b.id,bidRevision=b.revision})
    add(f,r,'receive','ore',1,'future','Blue');f:click(r,'Blue','Bid')
    eq(#f:view(r,'Blue').bids,0);assert(f:attribute('capcat_Blue_status','text'):find('changed',1,true))
end)

test('ledger separates Now completion from Future readiness and manual delivery is incremental',function()
    local f=makeFixture(Exchange,Runtime);f:card('w1','wood','Red');f:card('w2','wood','Red');local r=f:runtime()
    local posted=r.dispatch('Red',{type='post',kind='closed',give=basket({wood=1},{wood=3,ore=1}),receive=basket(nil,{sheep=1})})
    f:accept(r,posted.id);f:advance(4);open(f,r,'Red','Ledger')
    local term=assert(visibleText(f,'Red','wood'))
    eq(f:attribute(term,'tooltip'):find('wood Future',1,true)~=nil,true)
    eq(f:attribute(term,'tooltip'):find('Now',1,true),nil)
    f:click(r,'Red','Deliver');invoke(f,r,'Red',prefix('Red','give',1)..'plus');f:click(r,'Red','Deliver');f:advance(4)
    eq(f:view(r).contracts[1].legs[1].remaining.future.wood,2);eq(f:view(r).contracts[1].legs[1].remaining.future.ore,1)
    local unknown=f:view(r,'Green').contracts[1];eq(unknown.legs[1].readiness,nil)
    open(f,r,'Green','Ledger');local active=f.xml:sub(assert(f.xml:find('visibility="Green"',1,true)))
    eq(active:find('wood ● Future',1,true),nil);eq(active:find('wood ✓ Now',1,true),nil)
end)

test('open buy editor requests its fixed side and resource callbacks reject invalid indexes',function()
    local f=makeFixture(Exchange,Runtime);local r=f:runtime();open(f,r,'Red','New trade');f:click(r,'Red','Open buy')
    local p=add(f,r,'give','brick',2,'future')
    for _,value in ipairs({'-1','5','1.5','bad'}) do invoke(f,r,'Red',p..'resource',value) end
    eq(f:attribute(p..'resource','value'),'1');eq(f:attribute('capcat_Red_edit_give_label','text'),'Request')
    eq(f:attribute('capcat_Red_edit_receive','active'),'false');f:click(r,'Red','Post')
    local l=f:view(r).listings[1];eq(l.kind,'open_buy');eq(l.bundle.future.brick,2)
end)

test('advanced history updates only after committed settlement and survives resource selection',function()
    local f=makeFixture(Exchange,Runtime);f:card('w','wood','Red');local r=f:runtime()
    local posted=r.dispatch('Red',{type='post',kind='closed',give=basket({wood=1}),receive=basket(nil,{ore=1})})
    open(f,r,'Red');f:accept(r,posted.id)
    eq(f:attribute('capcat_Red_chart_message','text'),'No trades');eq(f:attribute('capcat_Red_chart_point_1','active'),'false')
    f:advance(4);eq(f:attribute('capcat_Red_chart_point_1','active'),'true');eq(f:attribute('capcat_Red_chart_point_1','text'),'');eq(f:attribute('capcat_Red_chart_point_1_icon_wood','active'),'true')
    invoke(f,r,'Red','capcat_Red_market_resource','2');eq(f:attribute('capcat_Red_chart_message','text'),'No trades')
    invoke(f,r,'Red','capcat_Red_market_resource','0');eq(f:attribute('capcat_Red_chart_point_1','active'),'true')
end)

test('reopening a subset bid retains omitted advertised pairs at zero for revision',function()
    local f=makeFixture(Exchange,Runtime);local r=f:runtime()
    local posted=r.dispatch('Red',{type='post',kind='open_sell',bundle=basket(nil,{wood=3,brick=3})})
    local l=f:view(r).listings[1]
    r.dispatch('Blue',{type='bid',listing=posted.id,revision=l.revision,fixed=basket(nil,{wood=1}),consideration=basket()})
    open(f,r,'Blue');invoke(f,r,'Blue','capcat_Blue_book_sells_row_1');f:click(r,'Blue','Bid')
    local brick=prefix('Blue','give',2)
    eq(f:attribute('capcat_Blue_edit_give_slot_2','active'),'true')
    eq(f:attribute(brick..'resource','value'),'1');eq(f:attribute(brick..'count','text'),'0')
    invoke(f,r,'Blue',brick..'plus');f:click(r,'Blue','Bid')
    local revised=f:view(r,'Blue').bids[1];eq(revised.fixed.future.wood,1);eq(revised.fixed.future.brick,1)
end)

test('concise action labels keep delivery timing and contractual terms in tooltips',function()
    local f=makeFixture(Exchange,Runtime);local r=f:runtime();open(f,r,'Red','New trade')
    local p=add(f,r,'give','ore',1,'future');eq(f:attribute(p..'when','text'),'Future');eq(f:attribute(p..'when','tooltip'),'Delivery timing')
    eq(f:attribute('capcat_Red_edit_submit','text'),'Post')
    for _,phrase in ipairs({'Post listing','Delivery timing:','Receipt timing:','Submit / revise bid'}) do eq(f.xml:find(phrase,1,true),nil) end
end)

print(string.format('%d UI tests, %d failures',tests,failures));if failures>0 then os.exit(1) end
