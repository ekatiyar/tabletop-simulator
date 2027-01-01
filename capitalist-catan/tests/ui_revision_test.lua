local E=dofile('exchange.lua')
local Runtime=dofile('runtime.lua')
local fixture=dofile('tests/fake_tts.lua')
local tests,failures=0,0
local function eq(a,b) assert(a==b,'expected '..tostring(b)..', got '..tostring(a)) end
local function test(name,fn)
    tests=tests+1;local ok,err=pcall(fn)
    if ok then print('PASS '..name) else failures=failures+1;print('FAIL '..name..': '..tostring(err)) end
end
local function open(f,r,seat,tab)
    r.click({color=seat},nil,'capcat_'..seat..'_toggle');if tab then f:click(r,seat,tab) end
end
local function invoke(f,r,seat,id,value)
    local name=assert(f:attribute(id,value~=nil and 'onValueChanged' or 'onClick'),'missing callback '..id)
    f.env[name:gsub('%(selectedIndex%)','')]({color=seat},value,id)
end
local function basket(now,future) return {immediate=now or {},future=future or {}} end
local function visible(f,seat,part,value)
    for i=1,24 do for j=1,6 do
        local id='capcat_'..seat..'_r'..i..'c'..j..part
        if f:active(id) and f:attribute(id,'text'):find(value,1,true) then return id end
    end end
end

test('settled contracts leave active ledger and remain available in completed history',function()
    local f=fixture(E,Runtime);f:card('w','wood','Red');local r=f:runtime()
    local id=f:post(r,{wood=1},{},'immediate','future');f:accept(r,id);f:advance(4)
    open(f,r,'Red','Ledger');assert(not visible(f,'Red','Text','Paid'))
    f:click(r,'Red','Completed');assert(visible(f,'Red','Text','Paid'))
    f:click(r,'Red','Details');assert(visible(f,'Red','Text','1 wood Now'))
    f:click(r,'Red','Back');assert(visible(f,'Red','Text','Paid'))
    f:click(r,'Red','Active');assert(not visible(f,'Red','Text','Paid'))
end)

test('ledger shows five active agreements before paging and cancellation archives them',function()
    local f=fixture(E,Runtime);local r=f:runtime()
    for i=1,6 do local id=f:post(r,{wood=i},{},'future','future');f:accept(r,id) end
    open(f,r,'Red','Ledger');assert(visible(f,'Red','Text','5 wood'));assert(not visible(f,'Red','Text','6 wood'))
    f:click(r,'Red','Next');assert(visible(f,'Red','Text','6 wood'));f:click(r,'Red','Cancel future')
    open(f,r,'Blue','Ledger');f:click(r,'Blue','Next');f:click(r,'Blue','Confirm cancel')
    assert(not visible(f,'Blue','Text','6 wood'));f:click(r,'Blue','Completed');assert(visible(f,'Blue','Text','Cancelled'))
end)

test('market separates own closed trades from negotiable open buys and sells',function()
    local f=fixture(E,Runtime);local r=f:runtime()
    r.dispatch('Red',{type='post',kind='open_sell',bundle=basket(nil,{wood=3})})
    r.dispatch('Blue',{type='post',kind='open_buy',bundle=basket(nil,{wood=2})})
    r.dispatch('Red',{type='post',kind='closed',give=basket(nil,{wood=1}),receive=basket(nil,{ore=1})})
    open(f,r,'Red')
    eq(f:attribute('capcat_Red_book_sells_label','text'),'Sells · 1')
    eq(f:attribute('capcat_Red_book_buys_label','text'),'Buys · 1')
    eq(f:attribute('capcat_Red_book_closed_label','text'),'Closed trades · 1')
    assert(f:attribute('capcat_Red_book_closed_row_1','tooltip'):find('1 wood Future',1,true))
    assert(f:attribute('capcat_Red_book_closed_row_1','tooltip'):find('1 ore Future',1,true))
    invoke(f,r,'Red','capcat_Red_book_sells_row_1');f:click(r,'Red','Cancel');eq(#f:view(r).listings,2)
end)

test('unified market defaults to all resources and retains resource filters per seat',function()
    local f=fixture(E,Runtime);local r=f:runtime()
    r.dispatch('Blue',{type='post',kind='closed',give=basket(nil,{wood=1}),receive=basket(nil,{ore=1})})
    r.dispatch('Blue',{type='post',kind='closed',give=basket(nil,{ore=1}),receive=basket(nil,{wood=2})})
    r.dispatch('Blue',{type='post',kind='open_sell',bundle=basket(nil,{brick=1})})
    open(f,r,'Red');eq(f:attribute('capcat_Red_market_resource','value'),'0')
    eq(f:attribute('capcat_Red_book_closed_label','text'),'Closed trades · 2')
    eq(f:attribute('capcat_Red_book_sells_label','text'),'Sells · 1')
    invoke(f,r,'Red','capcat_Red_market_resource','1')
    eq(f:attribute('capcat_Red_book_closed','active'),'false')
    eq(f:attribute('capcat_Red_book_closed_label','text'),'Closed trades · 0')
    eq(f:attribute('capcat_Red_book_sells_label','text'),'Sells · 1')
    eq(f:attribute('capcat_Red_book_buys_label','text'),'Buys · 1')
    eq(f:attribute('capcat_Red_book_sells_row_1_when','text'),'Future · ≈0.25 gold')
    eq(f:attribute('capcat_Red_book_buys_row_1_when','text'),'Future · ≈0.25 gold')
    invoke(f,r,'Red','capcat_Red_market_resource','2')
    eq(f:attribute('capcat_Red_book_closed_label','text'),'Closed trades · 0')
    eq(f:attribute('capcat_Red_book_sells_label','text'),'Sells · 1')
    invoke(f,r,'Red','capcat_Red_market_resource','0')
    eq(f:attribute('capcat_Red_book_closed','active'),'true')
    eq(f:attribute('capcat_Red_book_closed_label','text'),'Closed trades · 2')
    open(f,r,'Green');eq(f:attribute('capcat_Green_market_resource','value'),'0')
    eq(f:attribute('capcat_Green_book_closed_label','text'),'Closed trades · 2')
end)

test('filtered barter listings retain full mixed terms for acceptance',function()
    local f=fixture(E,Runtime);local r=f:runtime()
    r.dispatch('Blue',{type='post',kind='closed',give=basket(nil,{wood=2,brick=1}),receive=basket(nil,{wheat=3,ore=1})})
    open(f,r,'Red');invoke(f,r,'Red','capcat_Red_market_resource','1')
    eq(f:attribute('capcat_Red_book_closed','active'),'false')
    eq(f:attribute('capcat_Red_book_sells_label','text'),'Sells · 1')
    assert(f:attribute('capcat_Red_book_sells_row_1_when','text'):match('Future · ≈[%d.]+ gold'))
    local terms=f:attribute('capcat_Red_book_sells_row_1','tooltip')
    assert(terms:find('2 wood Future',1,true));assert(terms:find('3 wheat Future',1,true))
    invoke(f,r,'Red','capcat_Red_market_resource','4')
    eq(f:attribute('capcat_Red_book_buys_label','text'),'Buys · 1')
    assert(f:attribute('capcat_Red_book_buys_row_1_when','text'):match('Future · ≈[%d.]+ gold'))
    invoke(f,r,'Red','capcat_Red_book_buys_row_1');f:click(r,'Red','Accept')
    local c=f:view(r).contracts[1];assert(c)
    eq(c.legs[1].items.future.wood,2);eq(c.legs[1].items.future.brick,1)
    eq(c.legs[2].items.future.wheat,3);eq(c.legs[2].items.future.ore,1)
end)

test('activity updates are private unread badges cleared on viewing and reappear for revised bids',function()
    local f=fixture(E,Runtime);local r=f:runtime()
    local id=r.dispatch('Red',{type='post',kind='open_sell',bundle=basket(nil,{wood=4})}).id
    local l=f:view(r).listings[1];open(f,r,'Red')
    r.dispatch('Blue',{type='bid',listing=id,revision=l.revision,fixed=basket(nil,{wood=1}),consideration=basket(nil,{ore=1})})
    assert(f:attribute('capcat_Red_tab_activity','text')~='My activity')
    open(f,r,'Green');eq(f:attribute('capcat_Green_tab_activity','text'),'My activity')
    r.click({color='Red'},nil,'capcat_Red_tab_activity');eq(f:attribute('capcat_Red_tab_activity','text'),'My activity')
    r.click({color='Red'},nil,'capcat_Red_tab_market')
    r.dispatch('Blue',{type='bid',listing=id,revision=l.revision,fixed=basket(nil,{wood=2}),consideration=basket(nil,{ore=1})})
    assert(f:attribute('capcat_Red_tab_activity','text')~='My activity')
end)

test('ledger readiness badge follows partial inventory and clears after delivery without leaking',function()
    local f=fixture(E,Runtime);local r=f:runtime()
    local id=f:post(r,{wood=2},{},'future','future');f:accept(r,id)
    open(f,r,'Red');eq(f:attribute('capcat_Red_tab_ledger','text'),'Ledger')
    f:card('w','wood','Red');r.changed();f:advance(1)
    assert(f:attribute('capcat_Red_tab_ledger','text')~='Ledger')
    open(f,r,'Green');eq(f:attribute('capcat_Green_tab_ledger','text'),'Ledger')
    f:click(r,'Red','Ledger');f:click(r,'Red','Available');f:advance(4)
    eq(f:attribute('capcat_Red_tab_ledger','text'),'Ledger');eq(f:view(r).contracts[1].legs[1].remaining.future.wood,1)
end)

test('exchange UI offers the five base resources without a tradable gold asset',function()
    local f=fixture(E,Runtime);local r=f:runtime()
    local id=f:post(r,{wood=2},{ore=1},'future','future');eq(f:accept(r,id).ok,true)
    open(f,r,'Red','Market')
    assert(f:attribute('capcat_Red_chart_point_1','tooltip'):find('2 wood Future',1,true))
    assert(f:attribute('capcat_Red_chart_point_1','tooltip'):find('Implied gold per card',1,true))
    f:click(r,'Red','New trade')
    assert(not f.xml:find('>Gold</',1,true))
    assert(not f.xml:find('capcat_Red_gold_',1,true))
    assert(not f.xml:find('capcat_Red_balance',1,true))
end)

test('cancellation requests notify the other participant and activity shows the actionable contract',function()
    local f=fixture(E,Runtime);local r=f:runtime()
    local id=f:post(r,{wood=2},{},'future','future');f:accept(r,id)
    open(f,r,'Red','My activity');f:click(r,'Red','Market');open(f,r,'Blue','Ledger')
    f:click(r,'Blue','Cancel future')
    assert(f:attribute('capcat_Red_tab_activity','text')~='My activity')
    f:click(r,'Red','My activity');assert(visible(f,'Red','Button','Confirm cancel'))
    f:click(r,'Red','Details');f:click(r,'Red','Back');assert(visible(f,'Red','Button','Confirm cancel'))
    f:click(r,'Red','Confirm cancel');eq(f:view(r).contracts[1].status,'Cancelled')
end)

test('activity only acknowledges displayed updates and keeps off-page revised offers unread',function()
    local f=fixture(E,Runtime);local r=f:runtime()
    for i=1,6 do
        local l=r.dispatch('Red',{type='post',kind='open_sell',bundle=basket(nil,{wood=i})})
        local listing=f:view(r).listings[i]
        r.dispatch('Blue',{type='bid',listing=l.id,revision=listing.revision,fixed=basket(nil,{wood=1}),consideration=basket()})
    end
    open(f,r,'Red','My activity');assert(f:attribute('capcat_Red_tab_activity','text')~='My activity')
    f:click(r,'Red','Next');eq(f:attribute('capcat_Red_tab_activity','text'),'My activity')
    local listing=f:view(r).listings[1]
    r.dispatch('Blue',{type='bid',listing=listing.id,revision=listing.revision,fixed=basket(nil,{wood=1}),consideration=basket(nil,{ore=1})})
    assert(f:attribute('capcat_Red_tab_activity','text')~='My activity')
    f:click(r,'Red','Previous');eq(f:attribute('capcat_Red_tab_activity','text'),'My activity')
end)

test('activity keeps give and receive arrows consistent for owners and bidders on either open side',function()
    for _,kind in ipairs({'open_sell','open_buy'}) do
        local f=fixture(E,Runtime);local r=f:runtime()
        local posted=r.dispatch('Red',{type='post',kind=kind,bundle=basket(nil,{wheat=3})})
        local l=f:view(r).listings[1];eq(posted.ok,true)
        open(f,r,'Red','My activity')
        assert(visible(f,'Red','Text',kind=='open_sell' and 'Open sell' or 'Open buy'))
        local function terms(seat,expectedGive,expectedReceive)
            local count=0
            for row=1,24 do
                local left='capcat_'..seat..'_r'..row..'c1Text'
                local right='capcat_'..seat..'_r'..row..'c2Text'
                if f:active(left) and (f:attribute(left,'text') or ''):find('↗',1,true) then
                    local give=f:attribute(left,'text');local receive=f:attribute(right,'text')
                    assert(give:find('<color=#A34F36>↗</color>',1,true))
                    assert(receive:find('<color=#38633D>↙</color>',1,true))
                    assert((f:attribute(left,'tooltip') or ''):find('You give',1,true))
                    assert((f:attribute(right,'tooltip') or ''):find('You receive',1,true))
                    if give:find(expectedGive,1,true) and receive:find(expectedReceive,1,true) then count=count+1 end
                end
            end
            assert(count>0,'missing '..seat..' give '..expectedGive..' / receive '..expectedReceive)
        end
        terms('Red',kind=='open_sell' and '3 wheat' or 'Negotiable',kind=='open_sell' and 'Negotiable' or '3 wheat')
        local b=r.dispatch('Blue',{type='bid',listing=l.id,revision=l.revision,fixed=basket(nil,{wheat=2}),consideration=basket(nil,{ore=1})})
        eq(b.ok,true)
        terms('Red',kind=='open_sell' and '2 wheat' or '1 ore',kind=='open_sell' and '1 ore' or '2 wheat')
        open(f,r,'Blue','My activity')
        terms('Blue',kind=='open_sell' and '1 ore' or '2 wheat',kind=='open_sell' and '2 wheat' or '1 ore')
    end
end)

test('combined chart uses resource pictograms and only connects matching resource series',function()
    local f=fixture(E,Runtime);local r=f:runtime()
    local function trade(resource,quantity)
        local id=f:post(r,{[resource]=quantity},{},'future','future');eq(f:accept(r,id).ok,true)
    end
    trade('wood',1);trade('wheat',2);r.diceRolled({iResult=8});trade('wood',2);trade('wheat',3)
    open(f,r,'Red')
    eq(f:attribute('capcat_Red_market_resource','value'),'0')
    for i,item in ipairs({'wood','wheat','wood','wheat'}) do
        eq(f:attribute('capcat_Red_chart_point_'..i,'active'),'true')
        eq(f:attribute('capcat_Red_chart_point_'..i..'_icon_'..item,'active'),'true')
    end
    eq(f:attribute('capcat_Red_chart_line_1','active'),'false')
    eq(f:attribute('capcat_Red_chart_line_2','active'),'false')
    eq(f:attribute('capcat_Red_chart_line_3','active'),'true')
    eq(f:attribute('capcat_Red_chart_line_4','active'),'true')
    assert(f:attribute('capcat_Red_chart_line_3','color')~=f:attribute('capcat_Red_chart_line_4','color'))
    invoke(f,r,'Red','capcat_Red_market_resource','4')
    eq(f:attribute('capcat_Red_chart_point_1_icon_wheat','active'),'true')
    eq(f:attribute('capcat_Red_chart_point_2_icon_wheat','active'),'true')
    eq(f:attribute('capcat_Red_chart_point_3','active'),'false')
end)

print(string.format('%d revision UI tests, %d failures',tests,failures));if failures>0 then os.exit(1) end
