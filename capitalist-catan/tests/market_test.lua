local Market=dofile('market.lua')
local tests,failures=0,0
local function eq(a,b)
    assert(type(a)==type(b),'different types: '..type(a)..' / '..type(b))
    if type(a)~='table' then assert(a==b,'expected '..tostring(b)..', got '..tostring(a));return end
    for k,v in pairs(a) do eq(v,b[k]) end
    for k in pairs(b) do assert(a[k]~=nil,'missing '..tostring(k)) end
end
local function clone(x)
    if type(x)~='table' then return x end
    local y={};for k,v in pairs(x) do y[k]=clone(v) end;return y
end
local function test(name,body)
    tests=tests+1;local ok,err=pcall(body)
    if ok then print('PASS '..name) else failures=failures+1;print('FAIL '..name..': '..tostring(err)) end
end
local function basket(now,future) return {immediate=now or {},future=future or {}} end
local function contract(id,give,receive)
    return {id=tostring(id),listing='old'..id,kind='closed',legs={
        {from='Red',to='Blue',items=give,deliveries={}},
        {from='Blue',to='Red',items=receive,deliveries={}}}}
end
local function listing(id,give,receive)
    return {id=tostring(id),owner='Red',revision=id,kind='closed',give=give,receive=receive}
end
local function project(contracts,listings,options)
    options=clone(options or {});if options.resource==nil then options.resource='wood' end
    return Market.project({contracts=contracts or {},listings=listings or {}},options)
end
test('empty market defaults to all resources and both timings',function()
    local v=Market.project({contracts={},listings={}})
    eq(v.resource,'all');eq(v.spot,true);eq(v.future,true)
    eq(v.chart.points,{});eq(v.chart.message,'No trades');eq(v.chart.min,0);eq(v.chart.max,0.5);eq(v.chart.reference,0.25)
    eq(v.book.buys.rows,{});eq(v.book.sells.total,0);eq(v.book.closed.total,0)
end)

test('quantities net by resource and timing without hiding original barter terms',function()
    local terms=contract(1,basket({wood=3,ore=1},{wood=2}),basket({wood=1,ore=1},{brick=4}))
    terms.acceptedRoll=3
    local v=Market.project({contracts={terms}})
    eq(#v.chart.points,3)
    local now,future,brick=v.chart.points[1],v.chart.points[2],v.chart.points[3]
    eq(now.item,'wood');eq(now.quantity,2);eq(now.timing,'immediate');eq(now.roll,3)
    eq(future.item,'wood');eq(future.quantity,2);eq(future.timing,'future')
    eq(brick.item,'brick');eq(brick.quantity,4)
    eq(v.history.rows[1].terms.legs[1].items,terms.legs[1].items)
    local ore=project({terms},nil,{resource='ore'})
    eq(ore.chart.points,{});eq(ore.history.total,1)
end)

test('chart uses numeric acceptance order and original terms regardless of fulfillment',function()
    local first=contract(2,basket({wood=1}),basket())
    local later=contract(10,basket({wood=2}),basket())
    local input={contracts={later,first},listings={}}
    local before=Market.project(input)
    eq(before.chart.points[1].contract,'2');eq(before.chart.points[2].contract,'10')
    first.legs[1].remaining=basket();first.legs[1].deliveries={{id='20',items=basket({wood=1})}}
    first.legs[1].readiness={private='ignored'}
    eq(Market.project(input),before)
end)

test('Spot and Future filters work independently for the chart and resource history',function()
    local trades={contract(1,basket({wood=1}),basket()),contract(2,basket(nil,{wood=2}),basket())}
    local both=project(trades);local spot=project(trades,nil,{future=false});local future=project(trades,nil,{spot=false})
    eq(#both.chart.points,2);eq(#spot.chart.points,1);eq(spot.chart.points[1].timing,'immediate')
    eq(#future.chart.points,1);eq(future.chart.points[1].timing,'future')
    eq(spot.references,both.references);eq(future.references,both.references)
    eq(spot.history.rows[1].contract,'1');eq(future.history.rows[1].contract,'2')
    local off=project(trades,nil,{spot=false,future=false})
    eq(off.chart.points,{});eq(off.chart.message,'Select Spot or Future');eq(off.history.total,0)
end)

test('chart retains the latest forty observations for display while history keeps earlier trades',function()
    local trades={}
    for i=1,45 do trades[#trades+1]=contract(i,basket({wood=i==1 and 100 or i}),basket()) end
    local v=project(trades,nil,{historyPage=99})
    eq(#v.chart.points,40);eq(v.chart.points[1].contract,'6');eq(v.chart.points[40].contract,'45')
    eq(v.chart.mean,0);eq(v.chart.points[40].quantity,45);eq(v.history.page,12);eq(v.history.rows[1].contract,'45')
end)

test('resource barter implies prices in gold without a gold payment',function()
    local give,receive=basket({wood=1}),basket({brick=2})
    local wood=project({contract(1,give,receive)})
    local brick=project({contract(1,give,receive)},nil,{resource='brick'})
    local point=wood.chart.points[1]
    assert(math.abs(point.price-7/24)<1e-10)
    eq(point.estimated,true);eq(brick.chart.points[1].price,0.25)
    eq(wood.references.immediate.wood,point.price)
    eq(wood.references.future.wood,0.25)
    local order=listing(2,give,receive)
    local quote=project(nil,{order}).book.sells.rows[1]
    eq(quote.price,point.price);eq(quote.estimated,true);eq(quote.terms.receive,receive)
end)

test('gifts observe zero without training the estimator',function()
    local barter=contract(1,basket({wood=1}),basket({brick=2}))
    local gift=contract(2,basket({wood=2}),basket())
    local prior=project({barter})
    local v=project({barter,gift})
    eq(v.references,prior.references)
    eq(v.chart.points[2].price,0);eq(v.chart.points[2].estimated,false)
    assert(math.abs(v.chart.mean-prior.chart.points[1].price/3)<1e-10)
end)

test('all resources keeps whole closed orders and respects enabled timings',function()
    local a=listing(10,basket({wood=1}),basket(nil,{ore=2}))
    local b=listing(2,basket(),basket(nil,{wheat=2}))
    local v=Market.project({listings={a,b}})
    eq(v.book.sells.total,0);eq(v.book.buys.total,0);eq(v.book.closed.total,2)
    eq(v.book.closed.rows[1].listing,'2');eq(v.book.closed.rows[2].listing,'10')
    eq(v.book.closed.rows[2].terms.receive,a.receive)
    local spot=Market.project({listings={a,b}},{future=false})
    eq(v.book.closed.rows[2].observations[1].estimated,true)
    eq(#spot.book.closed.rows[1].observations,1)
    eq(spot.book.closed.total,1);eq(spot.book.closed.rows[1].listing,'10')
end)

test('filtered books break equal price ties by listing and timing and put negotiable orders last',function()
    local orders={listing(10,basket({wood=1}),basket({ore=2})),listing(2,basket({wood=1},{wood=2}),basket({ore=2})),
        listing(4,basket({ore=3}),basket({wood=2})),
        {id='1',owner='Blue',revision=1,kind='open_sell',bundle=basket({wood=1})}}
    local v=project(nil,orders)
    eq(v.book.closed.total,0);eq(v.book.sells.total,4);eq(v.book.buys.total,1)
    local first,second,third,fourth=table.unpack(v.book.sells.rows)
    eq(first.listing,'2');eq(first.timing,'immediate');eq(second.listing,'2');eq(second.timing,'future')
    eq(second.quantity,2);eq(third.listing,'10');eq(fourth.listing,'1')
    eq(v.book.buys.rows[1].listing,'4');eq(v.book.buys.rows[1].quantity,2)
    eq(project(nil,orders,{spot=false}).book.sells.total,1)
    eq(project(nil,orders,{resource='ore'}).book.sells.total,1)
end)

test('filtered prices rank cheaper sellers and higher bidders first',function()
    local l={listing(1,basket({wood=1}),basket({ore=3})),listing(2,basket({wood=2}),basket({ore=1})),
        listing(3,basket({ore=1}),basket({wood=2})),listing(4,basket({ore=3}),basket({wood=1}))}
    local v=project(nil,l)
    local sells,buys=v.book.sells.rows,v.book.buys.rows
    eq(sells[1].listing,'2');eq(sells[2].listing,'1');assert(sells[1].price<sells[2].price)
    eq(buys[1].listing,'4');eq(buys[2].listing,'3');assert(buys[1].price>buys[2].price)
end)

test('barter rows and gifts keep full terms and original captured revision',function()
    local barter=listing(7,basket({wood=1}),basket({brick=2}))
    local gift=listing(8,basket(),basket({wood=3}))
    local wood=project(nil,{barter,gift});local brick=project(nil,{barter},{resource='brick'})
    local sell,buy=wood.book.sells.rows[1],brick.book.buys.rows[1]
    eq(sell.item,'wood');eq(buy.item,'brick');eq(sell.quantity,1);eq(buy.quantity,2)
    eq(sell.listing,buy.listing);eq(sell.revision,7);eq(sell.terms.give,barter.give);eq(buy.terms.receive,barter.receive)
    eq(wood.book.buys.rows[1].terms.give,basket());eq(wood.book.buys.rows[1].quantity,3)
    sell.terms.receive.immediate.brick=99;eq(barter.receive.immediate.brick,2);eq(buy.terms.receive.immediate.brick,2)
end)

test('zero-net selected buckets appear on both sides with inseparable original terms',function()
    local l=listing(1,basket({wood=2,brick=1}),basket({wood=2,ore=3}))
    local v=project(nil,{l})
    eq(v.book.sells.total,1);eq(v.book.buys.total,1);eq(v.book.closed.total,0)
    for _,side in ipairs({'sells','buys'}) do
        local row=v.book[side].rows[1]
        eq(row.quantity,0);eq(row.direction,'neutral');eq(row.item,'wood')
        eq(row.terms.give,l.give);eq(row.terms.receive,l.receive);eq(row.revision,1)
    end
end)

test('book and history projections ignore private bids and hold independent copies',function()
    local trades={contract(1,basket({wood=1}),basket({ore=2}))}
    local l=listing(7,basket({wood=1}),basket({brick=1}))
    local public={contracts=trades,listings={l},bids={{consideration=basket({ore=99})}}}
    local projection=Market.project(public);local before=clone(projection)
    public.bids[1].consideration=basket({ore=1})
    eq(Market.project(public),before)
    projection.book.closed.rows[1].terms.give.immediate.wood=99
    projection.chart.points[1].terms.legs[1].items.immediate.wood=99
    eq(Market.project(public),before)
end)

test('open buys sells and closed sections paginate independently and clamp changed remainders',function()
    local l={}
    for i=1,10 do l[#l+1]=listing(i,basket({wood=1}),basket({ore=i})) end
    for i=11,17 do l[#l+1]={id=tostring(i),owner='Red',revision=i,kind='open_buy',bundle=basket({wood=i})} end
    for i=18,23 do l[#l+1]={id=tostring(i),owner='Red',revision=i,kind='open_sell',bundle=basket(nil,{wood=i})} end
    local v=project(nil,l,{resource='all',pages={sells=2,buys=2,closed=2}})
    eq(#v.book.sells.rows,2);eq(v.book.sells.rows[1].listing,'22');eq(v.book.sells.pages,2)
    eq(#v.book.buys.rows,3);eq(v.book.buys.rows[1].listing,'15');eq(v.book.buys.pages,2)
    eq(#v.book.closed.rows,4);eq(v.book.closed.rows[1].listing,'5');eq(v.book.closed.pages,3)
    v=project(nil,l,{resource='all',pages={closed=3}});eq(#v.book.closed.rows,2);eq(v.book.closed.rows[1].listing,'9')
    v=project(nil,{l[1]},{resource='all',pages={sells=99,buys=99,closed=99}})
    eq(v.book.closed.page,1);eq(v.book.sells.page,1);eq(v.book.buys.page,1)
end)

test('open book quantities and captured revisions follow current public remainders',function()
    local l={id='7',owner='Red',revision=4,kind='open_sell',bundle=basket({wood=5},{wood=3})}
    local old=project(nil,{l});l.bundle.immediate.wood=2;l.bundle.future.wood=nil;l.revision=8
    local current=project(nil,{l})
    eq(old.book.sells.rows[1].quantity,5);eq(old.book.sells.rows[1].revision,4)
    eq(current.book.sells.total,1);eq(current.book.sells.rows[1].quantity,2);eq(current.book.sells.rows[1].revision,8)
end)

print(string.format('%d market tests, %d failures',tests,failures))
if failures>0 then os.exit(1) end
