local E=dofile('exchange.lua')
local Runtime=dofile('runtime.lua')
local Market=dofile('market.lua')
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
    return nil,nil
end
local function visibleButton(f,seat,label)
    for row=1,24 do for cell=1,6 do
        local id='capcat_'..seat..'_r'..row..'c'..cell..'Button'
        if f:attribute(id,'active')=='true' and f:attribute(id,'text')==label then return id end
    end end
    return nil
end
local function basket(now,future) return {immediate=now or {},future=future or {}} end

test('post feedback clears successful forms, keeps kind and tab, and retains failed drafts',function()
    local f=fixture(E,Runtime);local r=f:runtime();open(f,r,'Red','New trade');f:click(r,'Red','Open buy')
    f:add(r,'Red','give','brick',2,'future');f:click(r,'Red','Post')
    assert(f:attribute('capcat_Red_status','text'):find('Posted #',1,true));eq(f:attribute('capcat_Red_status','active'),'true')
    eq(f:attribute('capcat_Red_editor','active'),'true');eq(f:attribute('capcat_Red_edit_give_slot_1','active'),'false')
    eq(f:attribute('capcat_Red_edit_give_label','text'),'Request')
    f:click(r,'Red','Closed');local slot=f:add(r,'Red','give','ore',2,'immediate');f:click(r,'Red','Post')
    eq(f:attribute(slot..'_count','text'),'2');eq(f:attribute(slot..'_resource','value'),'4')
    assert(f:attribute('capcat_Red_status','text'):find('Not enough',1,true));eq(#f:view(r).listings,1)
end)

test('market includes own open and closed listings and activity retains owner actions',function()
    local f=fixture(E,Runtime);local r=f:runtime()
    r.dispatch('Red',{type='post',kind='open_sell',bundle=basket(nil,{wood=4})})
    r.dispatch('Blue',{type='post',kind='closed',give=basket(nil,{wood=2}),receive=basket(nil,{ore=1})})
    open(f,r,'Red');eq(f:attribute('capcat_Red_advanced','active'),'true')
    eq(f:attribute('capcat_Red_book_buys_label','text'),'Buys · 0')
    eq(f:attribute('capcat_Red_book_sells_label','text'),'Sells · 1')
    eq(f:attribute('capcat_Red_book_closed_label','text'),'Closed trades · 1')
    f:click(r,'Red','My activity');assert(visibleText(f,'Red','#1'))
    local id=f:post(r,{wood=1},{ore=2},'future','future');f:accept(r,id)
    f:click(r,'Red','Market');eq(f:attribute('capcat_Red_chart_point_1','active'),'true')
end)

test('ledger hides paid and empty legs, preserves terms in details, and permits mutual cancel',function()
    local f=fixture(E,Runtime);f:card('w','wood','Red');local r=f:runtime()
    local id=f:post(r,{wood=1},{sheep=2},'immediate','future');f:accept(r,id);f:advance(4)
    open(f,r,'Red','Ledger');local term=assert(visibleText(f,'Red','sheep'))
    eq(f:attribute(term,'tooltip'):find('sheep',1,true)~=nil,true)
    local paid=visibleText(f,'Red','wood');eq(paid,nil)
    f:click(r,'Red','Details');assert(f.xml:find('1 wood Now',1,true));f:click(r,'Red','Back')
    f:click(r,'Red','Cancel future');local c=f:view(r).contracts[1];eq(c.cancellation.by,'Red')
    open(f,r,'Blue','Ledger');f:click(r,'Blue','Confirm cancel');eq(f:view(r).contracts[1].status,'Cancelled')
    eq(f:view(r).contracts[1].legs[2].remaining.future.sheep,nil)
end)

test('cancellation controls are participant only and stale confirmation cannot cancel a changed debt',function()
    local f=fixture(E,Runtime);f:card('w','wood','Red');local r=f:runtime()
    local id=f:post(r,{wood=2},{sheep=2},'future','future');f:accept(r,id)
    open(f,r,'Red','Ledger');f:click(r,'Red','Cancel future');open(f,r,'Blue','Ledger')
    local name=nil
    for i=1,16 do for j=1,6 do local id='capcat_Blue_r'..i..'c'..j..'Button'
        if f:attribute(id,'active')=='true' and f:attribute(id,'text')=='Confirm cancel' then name=f:attribute(id,'onClick') end
    end end
    local old=assert(f.env[assert(name)]);old({color='Green'},nil);eq(f:view(r).contracts[1].status,'Pending')
    local c=f:view(r).contracts[1];r.dispatch('Red',{type='deliver',contract=c.id,leg=1,items={wood=1}});f:advance(4)
    old({color='Blue'},nil);eq(f:view(r).contracts[1].status,'Pending');eq(f:view(r).contracts[1].cancellation,nil)
    f:click(r,'Red','Cancel future');f:click(r,'Red','Withdraw');eq(f:view(r).contracts[1].cancellation,nil)
    open(f,r,'Green','Ledger');local forbidden=visibleButton(f,'Green','Cancel future');eq(forbidden,nil)
end)

test('market history uses status, roll, and full terms with usable back navigation',function()
    local f=fixture(E,Runtime);local r=f:runtime();r.diceRolled({iResult=8})
    local id=f:post(r,{wood=2},{ore=4},'future','future');f:accept(r,id)
    r.diceRolled({iResult=6});local second=f:post(r,{wood=1},{ore=3},'future','future');f:accept(r,second)
    open(f,r,'Red')
    assert(f.xml:find('>Roll</Text>',1,true));eq(f:attribute('capcat_Red_chart_first','text'),'1')
    eq(f:attribute('capcat_Red_chart_last','text'),'2')
    local tooltip=f:attribute('capcat_Red_chart_point_1','tooltip');assert(tooltip:find('Roll 1',1,true));assert(tooltip:find('2 wood',1,true))
    eq(f:attribute('capcat_Red_chart_point_1','width'),'28')
    f:click(r,'Red','History');eq(f:attribute('capcat_Red_advanced','active'),'false')
    assert(f.xml:find('Pending',1,true));assert(f.xml:find('Roll 1',1,true));assert(f.xml:find('2 wood',1,true))
    f:click(r,'Red','Back');eq(f:attribute('capcat_Red_advanced','active'),'true')
end)

test('public projection forwards roll and status but excludes consent and private fields',function()
    local seen=false
    local market={project=function(public,options)
        for _,c in ipairs(public.contracts) do
            seen=true;eq(c.status,'Pending');eq(c.acceptedRoll,1);eq(c.cancellation,nil);eq(c.revision,nil)
            for _,leg in ipairs(c.legs) do eq(leg.readiness,nil);eq(leg.deliveries,nil);eq(leg.remaining,nil) end
        end
        return Market.project(public,options)
    end}
    local f=fixture(E,Runtime);local r=Runtime(E,market,f.env,'');r.load('');f:advance(4);r.diceRolled({iResult=8})
    local id=f:post(r,{wood=1},{sheep=1},'future','future');f:accept(r,id)
    local c=f:view(r).contracts[1];r.dispatch('Red',{type='cancel_future',contract=c.id,revision=c.revision})
    open(f,r,'Red');eq(seen,true)
end)

test('book rows retain readable names seat chips and seat identities in tooltips',function()
    local f=fixture(E,Runtime);f.env.Player.Blue.steam_name='Alice';local r=f:runtime()
    r.dispatch('Blue',{type='post',kind='open_buy',bundle=basket(nil,{ore=1})})
    open(f,r,'Red');local tooltip=f:attribute('capcat_Red_book_buys_row_1','tooltip')
    assert(tooltip:find('Alice',1,true));assert(tooltip:find('Blue',1,true))
end)

test('scroll views explicitly autohide, align content to top and retain independent window positions',function()
    local f=fixture(E,Runtime);local r=f:runtime();open(f,r,'Red','New trade')
    f.env.UI.setAttribute('capcat_Red_window','offsetXY','73 -21')
    f:add(r,'Red','give','wood',1,'future')
    for _,id in ipairs({'capcat_Red_normal','capcat_Red_edit_give_scroll','capcat_Red_edit_receive_scroll'}) do
        eq(f:attribute(id,'verticalScrollbarVisibility'),'AutoHide')
    end
    eq(f:attribute('capcat_Red_edit_give_content','rectAlignment'),'UpperLeft')
    for i=1,11 do f:add(r,'Red','give','wood',1,'future') end
    eq(f:attribute('capcat_Red_edit_give_content','height'),'388')
    f:click(r,'Red','Market');eq(f:attribute('capcat_Red_window','offsetXY'),'73 -21')
end)

test('participant pairs keep chips in views and plain seat identities in every terms tooltip',function()
    local f=fixture(E,Runtime);f.env.Player.Red.steam_name='Alice';f.env.Player.Blue.steam_name='Bob'
    local r=f:runtime();local id=f:post(r,{wood=2},{ore=4},'future','future');eq(f:accept(r,id).ok,true)
    f:card('paid','wood','Red');local c=f:view(r).contracts[1]
    eq(r.dispatch('Red',{type='deliver',contract=c.id,leg=1,items={wood=1}}).ok,true);f:advance(4)
    local function pair()
        local id,value=visibleText(f,'Red','Alice');assert(id)
        local tooltip=f:attribute(id,'tooltip')
        assert(value:find('<color=#C3483E>■</color> Alice',1,true));assert(value:find('<color=#3B74B8>■</color> Bob',1,true))
        assert(tooltip:find('Alice · Red → Bob · Blue',1,true));eq(tooltip:find('<color',1,true),nil)
    end
    open(f,r,'Red','Ledger');pair()
    f:click(r,'Red','Details');pair()
    f:click(r,'Red','Back');f:click(r,'Red','Market')
    local tooltip=f:attribute('capcat_Red_chart_point_1','tooltip')
    assert(tooltip:find('Alice · Red → Bob · Blue: 2 wood Future',1,true));eq(tooltip:find('<color',1,true),nil)
    f:click(r,'Red','History');local id,value=visibleText(f,'Red','Alice');assert(id)
    assert(value:find('<color=#C3483E>■</color> Alice',1,true));assert(value:find('<color=#3B74B8>■</color> Bob',1,true))
    tooltip=f:attribute(id,'tooltip')
    assert(tooltip:find('Alice · Red → Bob · Blue: 2 wood Future',1,true))
    assert(tooltip:find('Bob · Blue → Alice · Red: 4 ore Future',1,true));eq(tooltip:find('<color',1,true),nil)
end)

print(string.format('%d UI polish tests, %d failures',tests,failures))
if failures>0 then os.exit(1) end
