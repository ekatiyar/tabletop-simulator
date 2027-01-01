local Market = {}
local resources = {'wood', 'brick', 'sheep', 'wheat', 'ore'}
local timings = {'immediate', 'future'}
local floor = 0.25
local rank = {}
for i,item in ipairs(resources) do rank[item] = i end
local function copy(value)
    if type(value) ~= 'table' then return value end
    local result = {}; for k,v in pairs(value) do result[k] = copy(v) end; return result
end
local function ordered(values)
    local result = {}; for _,value in pairs(values or {}) do result[#result+1] = value end
    table.sort(result,function(a,b) return tonumber(a.id) < tonumber(b.id) end)
    return result
end
local function net(give,receive,item,when)
    return (give[when][item] or 0) - (receive[when][item] or 0)
end
local function freshReferences()
    local references = {immediate={},future={}}
    for _,when in ipairs(timings) do
        for _,item in ipairs(resources) do references[when][item] = floor end
    end
    return references
end
local function empty(basket)
    return next(basket.immediate)==nil and next(basket.future)==nil
end
local function fit(buckets,references)
    local maxQuantity,maxPrice = 1,floor
    for _,bucket in ipairs(buckets) do
        bucket.prior = references[bucket.timing][bucket.item]
        maxQuantity = math.max(maxQuantity,bucket.quantity);maxPrice = math.max(maxPrice,bucket.prior)
    end
    -- Common scaling leaves the quadratic unchanged and avoids squaring huge notionals.
    local S,c = 0,0
    for _,bucket in ipairs(buckets) do
        bucket.b = (bucket.net/maxQuantity)*(bucket.prior/maxPrice)
        bucket.lower = floor/bucket.prior-1
        bucket.bound = false
        S = S + bucket.b*bucket.b;c = c + bucket.b
    end
    for _=1,#buckets+1 do
        local numerator,denominator = c,1
        for _,bucket in ipairs(buckets) do
            if bucket.bound then numerator = numerator + bucket.b*bucket.lower
            else denominator = denominator + bucket.b*bucket.b/S end
        end
        local residual,changed = numerator/denominator,false
        for _,bucket in ipairs(buckets) do
            if not bucket.bound then
                bucket.x = -bucket.b*residual/S
                if bucket.x < bucket.lower then bucket.bound = true;changed = true end
            end
        end
        if not changed then
            for _,bucket in ipairs(buckets) do
                bucket.price = bucket.bound and floor or math.max(floor,bucket.prior*(1+bucket.x))
            end
            return
        end
    end
    error('market_fit_failed')
end
local function quote(give,receive,references)
    local buckets = {}
    for _,when in ipairs(timings) do
        for _,item in ipairs(resources) do
            local quantity = net(give,receive,item,when)
            if quantity~=0 then
                buckets[#buckets+1] = {item=item,timing=when,net=quantity,quantity=math.abs(quantity)}
            end
        end
    end
    if #buckets==0 then return buckets end
    local gift = empty(give) or empty(receive)
    if not gift then fit(buckets,references) end
    for _,bucket in ipairs(buckets) do
        if gift then bucket.price=0 end
        bucket.estimated = not gift
    end
    return buckets
end
local function acceptedTerms(contract)
    local legs = {}
    for i,leg in ipairs(contract.legs) do legs[i] = {from=leg.from,to=leg.to,items=copy(leg.items)} end
    local status = contract.status
    if not status then
        status = next(legs[1].items.future) or next(legs[2].items.future)
        status = status and 'Pending' or 'Paid'
    end
    return {id=contract.id,listing=contract.listing,kind=contract.kind,legs=legs,
        acceptedRoll=contract.acceptedRoll or 0,status=status}
end
local function listedTerms(listing)
    return {id=listing.id,owner=listing.owner,revision=listing.revision,kind=listing.kind,
        give=copy(listing.give),receive=copy(listing.receive),bundle=copy(listing.bundle)}
end
local function enabled(when,options) return when=='immediate' and options.spot or when=='future' and options.future end
local function chart(points,options)
    local recent = {}
    for i=math.max(1,#points-39),#points do recent[#recent+1] = points[i] end
    local result = {points=recent,reference=floor,estimated=false,min=0,max=0.5}
    if not options.spot and not options.future then result.message='Select Spot or Future';return result end
    if #recent==0 then result.message='No trades';return result end
    local mean,weight,low,high = 0,0,floor,floor
    for _,p in ipairs(recent) do
        weight = weight+p.quantity;mean = mean+(p.price-mean)*(p.quantity/weight)
        low = math.min(low,p.price);high = math.max(high,p.price)
        result.estimated = result.estimated or p.estimated
    end
    result.mean = mean
    if high>low then
        local padding = (high-low)*0.1
        result.min = math.max(0,low-padding);result.max = high+padding
    end
    return result
end
local function bookRow(listing,item,when,quantity,direction)
    return {listing=listing.id,revision=listing.revision,owner=listing.owner,timing=when,
        quantity=quantity,direction=direction,item=item,terms=listedTerms(listing)}
end
local function page(rows,requested)
    local pages = math.max(1,math.ceil(#rows/4))
    local index = math.max(1,math.min(pages,math.floor(tonumber(requested) or 1)))
    local result = {rows={},page=index,pages=pages,total=#rows}
    for i=(index-1)*4+1,math.min(index*4,#rows) do result.rows[#result.rows+1] = rows[i] end
    return result
end
local function book(listings,options,references)
    local sells,buys,closed = {},{},{}
    for _,listing in ipairs(ordered(listings)) do
        if listing.kind=='closed' then
            local quotes = quote(listing.give,listing.receive,references)
            if options.resource=='all' then
                local matches = false
                for _,when in ipairs(timings) do if enabled(when,options) then
                    matches=matches or next(listing.give[when])~=nil or next(listing.receive[when])~=nil
                end end
                if matches then
                    local observations = {}
                    for _,bucket in ipairs(quotes) do
                        if enabled(bucket.timing,options) then
                            observations[#observations+1] = {item=bucket.item,timing=bucket.timing,price=bucket.price,estimated=bucket.estimated}
                        end
                    end
                    closed[#closed+1]={listing=listing.id,revision=listing.revision,owner=listing.owner,
                        terms=listedTerms(listing),observations=observations}
                end
            else
                for _,when in ipairs(timings) do if enabled(when,options) then
                    local item = options.resource
                    if listing.give[when][item] or listing.receive[when][item] then
                        local quantity = net(listing.give,listing.receive,item,when)
                        local direction = quantity>0 and 'sell' or (quantity<0 and 'buy' or 'neutral')
                        local row = bookRow(listing,item,when,math.abs(quantity),direction)
                        for _,bucket in ipairs(quotes) do
                            if bucket.item==item and bucket.timing==when then
                                row.price,row.estimated = bucket.price,bucket.estimated
                                break
                            end
                        end
                        if quantity>=0 then sells[#sells+1]=row end
                        if quantity<=0 then buys[#buys+1]=copy(row) end
                    end
                end end
            end
        else
            local target = listing.kind=='open_sell' and sells or buys
            for _,when in ipairs(timings) do if enabled(when,options) then
                for _,item in ipairs(resources) do
                    local quantity=listing.bundle[when][item]
                    if quantity and (options.resource=='all' or item==options.resource) then
                        local direction = listing.kind=='open_sell' and 'sell' or 'buy'
                        target[#target+1] = bookRow(listing,item,when,quantity,direction)
                    end
                end
            end end
        end
    end
    local function sorted(a,b,ascending)
        if (a.price==nil)~=(b.price==nil) then return a.price~=nil end
        if a.price~=nil and a.price~=b.price then
            if ascending then return a.price<b.price end
            return a.price>b.price
        end
        if a.listing~=b.listing then return tonumber(a.listing)<tonumber(b.listing) end
        if a.timing~=b.timing then return a.timing=='immediate' end
        return rank[a.item]<rank[b.item]
    end
    table.sort(sells,function(a,b) return sorted(a,b,true) end)
    table.sort(buys,function(a,b) return sorted(a,b,false) end)
    local pages = options.pages or {}
    return {sells=page(sells,pages.sells),buys=page(buys,pages.buys),closed=page(closed,pages.closed)}
end
function Market.project(public,options)
    options = options or {}
    local selected = {resource=options.resource or 'all',spot=options.spot~=false,future=options.future~=false,pages=options.pages}
    local supported = selected.resource=='all'
    for _,item in ipairs(resources) do if item==selected.resource then supported=true end end
    assert(supported,'invalid_resource')
    local points,history,references = {},{},freshReferences()
    for _,contract in ipairs(ordered(public.contracts)) do
        local give,receive = contract.legs[1].items,contract.legs[2].items
        local terms = acceptedTerms(contract)
        local observations = {}
        for _,bucket in ipairs(quote(give,receive,references)) do
            local item,when = bucket.item,bucket.timing
            if bucket.estimated then references[when][item] = bucket.price end
            if (selected.resource=='all' or selected.resource==item) and enabled(when,selected) then
                local point = {contract=contract.id,roll=terms.acceptedRoll,item=item,timing=when,
                    quantity=bucket.quantity,price=bucket.price,estimated=bucket.estimated,terms=copy(terms)}
                points[#points+1] = point
                observations[#observations+1] = {item=item,timing=when,price=bucket.price,estimated=bucket.estimated}
            end
        end
        local matches = false
        for _,when in ipairs(timings) do
            if enabled(when,selected) then
                if selected.resource=='all' then matches = matches or next(give[when])~=nil or next(receive[when])~=nil
                else matches = matches or give[when][selected.resource]~=nil or receive[when][selected.resource]~=nil end
            end
        end
        if matches then
            history[#history+1] = {contract=contract.id,roll=terms.acceptedRoll,status=terms.status,
                terms=terms,observations=observations}
        end
    end
    return {resource=selected.resource,spot=selected.spot,future=selected.future,references=references,
        chart=chart(points,selected),history=page(history,options.historyPage),book=book(public.listings,selected,references)}
end
return Market
