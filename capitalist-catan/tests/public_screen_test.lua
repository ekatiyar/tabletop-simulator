local E=dofile('exchange.lua')
local Runtime=dofile('runtime.lua')
local fixture=dofile('tests/fake_tts.lua')
local tests,failures=0,0
local function eq(a,b) assert(a==b,'expected '..tostring(b)..', got '..tostring(a)) end
local function test(name,fn)
    tests=tests+1;local ok,err=pcall(fn)
    if ok then print('PASS '..name) else failures=failures+1;print('FAIL '..name..': '..tostring(err)) end
end
local function basket(now,future) return {immediate=now or {},future=future or {}} end
local function setup()
    local f,s=fixture(E,Runtime),fixture(E,Runtime)
    f.objects.ca7ca7={tag='Block',UI=s.env.UI,getGUID=function() return 'ca7ca7' end}
    return f,s,f:runtime()
end
local function optional(s,id,key)
    local ok,value=pcall(s.attribute,s,id,key)
    if not ok or value==nil then return nil end
    return value
end
local function closed(r,seat,item,quantity)
    local result=r.dispatch(seat,{type='post',kind='closed',give=basket(nil,{[item]=quantity}),receive=basket(nil,{[item=='ore' and 'wheat' or 'ore']=quantity})})
    eq(result.ok,true);return result.id
end
local function openPrivate(f,r)
    r.click({color='Red'},nil,'capcat_Red_toggle')
end

test('public screen mounts and renders all resource books while every private menu is closed',function()
    local f,s,r=setup()
    assert(s:attribute('capcat_public_screen','active')~='false')
    for _,seat in ipairs({'Orange','Red','White','Purple','Blue','Green'}) do eq(f:attribute('capcat_'..seat..'_window','active'),'false') end
    eq(r.dispatch('Red',{type='post',kind='open_sell',bundle=basket(nil,{wood=3})}).ok,true)
    eq(r.dispatch('Blue',{type='post',kind='open_buy',bundle=basket(nil,{ore=2})}).ok,true)
    closed(r,'Red','wheat',1)
    eq(s:attribute('capcat_public_book_sells_label','text'),'Sells · 1')
    eq(s:attribute('capcat_public_book_buys_label','text'),'Buys · 1')
    eq(s:attribute('capcat_public_book_closed_label','text'),'Closed trades · 1')
    assert(s:attribute('capcat_public_book_closed_row_1','tooltip'):find('1 wheat Future',1,true))
    assert(s:attribute('capcat_public_book_closed_row_1','tooltip'):find('1 ore Future',1,true))
    eq(s:attribute('capcat_public_book_sells_row_1_give_wood','active'),'true')
    eq(s:attribute('capcat_public_book_buys_row_1_give_ore','active'),'true')
end)

test('public chart and baskets match the private all resources market for barter',function()
    local f,s,r=setup()
    r.diceRolled({iResult=8})
    local first=f:post(r,{wood=2},{brick=4},'future','future');eq(f:accept(r,first).ok,true)
    r.diceRolled({iResult=6})
    local second=f:post(r,{ore=1},{wheat=2},'future','future');eq(f:accept(r,second).ok,true)
    closed(r,'Blue','brick',2);openPrivate(f,r)
    for _,part in ipairs({'heading','min','max','first','last'}) do
        eq(s:attribute('capcat_public_chart_'..part,'text'),f:attribute('capcat_Red_chart_'..part,'text'))
    end
    for i=1,3 do
        local a,b='capcat_public_chart_point_'..i,'capcat_Red_chart_point_'..i
        for _,key in ipairs({'active','offsetXY','tooltip'}) do eq(s:attribute(a,key),f:attribute(b,key)) end
        eq(s:attribute(a..'_future','active'),f:attribute(b..'_future','active'))
        eq(s:attribute(a..'_estimate','active'),'true')
        for _,item in ipairs({'wood','brick','sheep','wheat','ore'}) do eq(s:attribute(a..'_icon_'..item,'active'),f:attribute(b..'_icon_'..item,'active')) end
    end
    assert(s:attribute('capcat_public_book_closed_row_1','tooltip'):find('Implied gold per card',1,true))
    eq(s:attribute('capcat_public_book_closed_row_1','tooltip'),f:attribute('capcat_Red_book_closed_row_1','tooltip'))
end)

test('public display excludes private bids balances and trade or filter actions',function()
    local f,s,r=setup()
    local result=r.dispatch('Red',{type='post',kind='open_sell',bundle=basket(nil,{wood=1})});eq(result.ok,true)
    local listing=f:view(r).listings[1]
    eq(r.dispatch('Blue',{type='bid',listing=result.id,revision=listing.revision,fixed=basket(nil,{wood=1}),consideration=basket(nil,{sheep=97})}).ok,true)
    local id=f:post(r,{ore=1},{brick=2},'future','future');eq(f:accept(r,id).ok,true)
    assert(not s.xml:find('97 sheep',1,true));assert(not s.xml:find('balance',1,true));assert(not s.xml:find('visibility=',1,true))
    for _,part in ipairs({'market_resource','market_spot','market_future','market_history','chart_point_1','book_sells_row_1','book_closed_row_1'}) do
        eq(optional(s,'capcat_public_'..part,'onClick'),nil)
        eq(optional(s,'capcat_public_'..part,'onValueChanged'),nil)
    end
    r.screenClick({color='Grey'},nil,'capcat_public_book_sells_row_1')
    r.screenClick({color='Grey'},nil,'capcat_Red_tab_compose')
    eq(#f:view(r).listings,1);eq(#f:view(r).contracts,1);eq(#f:view(r,'Red').bids,1)
    eq(f:attribute('capcat_Red_window','active'),'false')
end)

test('spectators and other seats share pagination independently of private resource filters',function()
    local f,s,r=setup()
    for i=1,6 do closed(r,'Blue',i%2==0 and 'ore' or 'wood',i) end
    eq(s:attribute('capcat_public_book_closed_page','text'),'1 / 2')
    eq(s:attribute('capcat_public_book_closed_next','onClick'),'Global/capcatScreenClick')
    r.screenClick({color='Grey'},nil,'capcat_public_book_closed_next')
    eq(s:attribute('capcat_public_book_closed_page','text'),'2 / 2')
    assert(s:attribute('capcat_public_book_closed_row_1_owner','text'):find('#5',1,true))
    openPrivate(f,r);f:invoke(r,'Red','capcat_Red_market_resource','1')
    eq(f:attribute('capcat_Red_book_closed','active'),'false')
    eq(s:attribute('capcat_public_book_closed','active'),'true')
    eq(s:attribute('capcat_public_book_closed_label','text'),'Closed trades · 6')
    eq(s:attribute('capcat_public_book_closed_page','text'),'2 / 2')
    r.screenClick({color='Green'},nil,'capcat_public_book_closed_prev')
    eq(s:attribute('capcat_public_book_closed_page','text'),'1 / 2')
    eq(f:attribute('capcat_Red_market_resource','value'),'1')
end)

test('public updates clamp pages after cancellation and reset clears chart and books',function()
    local f,s,r=setup()
    for i=1,5 do closed(r,'Blue','wood',i) end
    r.screenClick({color='Grey'},nil,'capcat_public_book_closed_next')
    eq(s:attribute('capcat_public_book_closed_page','text'),'2 / 2')
    local listing=f:view(r).listings[5]
    eq(r.dispatch('Blue',{type='cancel',listing=listing.id,revision=listing.revision}).ok,true)
    eq(s:attribute('capcat_public_book_closed_page','text'),'1 / 1')
    eq(s:attribute('capcat_public_book_closed_label','text'),'Closed trades · 4')
    local a=f:post(r,{ore=1},{brick=1},'future','future');eq(f:accept(r,a).ok,true)
    eq(s:attribute('capcat_public_chart_point_1','active'),'true')
    r.reset()
    for _,section in ipairs({'sells','buys','closed'}) do eq(s:attribute('capcat_public_book_'..section..'_row_1','active'),'false') end
    eq(s:attribute('capcat_public_chart_point_1','active'),'false')
    eq(s:attribute('capcat_public_book_closed_page','text'),'1 / 1')
end)

test('object UI loading defers attribute updates and state changes do not rebuild its XML',function()
    local f,s=fixture(E,Runtime),fixture(E,Runtime)
    local ui=s.env.UI;local builds,writes=0,0
    local setXml,setAttribute=ui.setXml,ui.setAttribute
    ui.setXml=function(xml) builds=builds+1;setXml(xml);ui.loading=true end
    ui.setAttribute=function(id,key,value) assert(not ui.loading,'attribute written before object UI ready');writes=writes+1;setAttribute(id,key,value) end
    f.objects.ca7ca7={tag='Block',UI=ui,getGUID=function() return 'ca7ca7' end}
    local r=Runtime(E,dofile('market.lua'),f.env,'<!-- legacy UI -->');r.load('')
    f:advance(0.1);eq(builds,1);eq(writes,0)
    ui.loading=false;f:advance(4);assert(writes>0)
    closed(r,'Blue','sheep',1);eq(builds,1)
    eq(s:attribute('capcat_public_book_closed_label','text'),'Closed trades · 1')
    r.diceRolled({iResult=8});r.changed();f:advance(2);eq(builds,1)
    r.reset();eq(builds,1)
end)

test('saves without the optional world screen continue using private exchange windows',function()
    local f=fixture(E,Runtime);local r=f:runtime();closed(r,'Blue','wood',1);openPrivate(f,r)
    eq(f:attribute('capcat_Red_book_closed_label','text'),'Closed trades · 1')
    r.reset();eq(f:attribute('capcat_Red_window','active'),'false')
end)

print(string.format('%d public screen tests, %d failures',tests,failures));if failures>0 then os.exit(1) end
