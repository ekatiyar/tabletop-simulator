return function(Exchange, Market, env, originalUI)
    local R = {}
    local seats = {'Orange','Red','White','Purple','Blue','Green'}
    local items = {'wood','brick','sheep','wheat','ore'}
    local names = {wood='Lumber',brick='Bricks',sheep='Wool',wheat='Grain',ore='Ore'}
    local byName, seatSet = {}, {}
    for item,name in pairs(names) do byName[name]=item end
    for _,seat in ipairs(seats) do seatSet[seat]=true end
    local state = Exchange.propose(nil,nil,{type='reset'},{})
    local pending, busy, ready, blocked, generation, attempt = nil,false,false,nil,0,0
    local unrestored = nil
    local timer, debounce, baseUI, lastInventory = nil,false,originalUI or env.UI.getXml(),nil
    local windows, actions, actionId = {},{},0
    local sharedMarket={market={resource='all',spot=true,future=true,pages={}}}
    local screenObject,screenAttributes,screenActions=nil,{},{}
    local render, reconcile, rollback = nil, nil, nil
    local remainders = {}
    local lastResetGeneration = 0

    local function copy(x)
        if type(x)~='table' then return x end
        local y={};for k,v in pairs(x) do y[k]=copy(v) end;return y
    end
    local function same(a,b)
        if type(a)~=type(b) then return false end
        if type(a)~='table' then return a==b end
        for k,v in pairs(a) do if not same(v,b[k]) then return false end end
        for k in pairs(b) do if a[k]==nil then return false end end
        return true
    end
    local function window(seat)
        if not windows[seat] then windows[seat]={open=false,tab='market',page=1,message=''} end
        return windows[seat]
    end
    local function notify(seat,message,ok)
        if seatSet[seat] then window(seat).message=message;window(seat).messageOk=ok==true end
    end
    local function hand(seat)
        local player=env.Player[seat]
        return player and player.getHandObjects(1) or {}
    end
    local function cards(objects)
        local result={}
        for _,object in ipairs(objects) do
            if object.tag=='Card' then
                result[#result+1]={guid=object.getGUID(),item=byName[object.getName()],object=object}
            elseif object.tag=='Deck' then
                for _,entry in ipairs(object.getObjects()) do
                    result[#result+1]={guid=entry.guid,item=byName[entry.nickname],container=object}
                end
            end
        end
        return result
    end
    function R.snapshot()
        local inventory={}
        for _,seat in ipairs(seats) do
            local counts={};inventory[seat]=counts
            for _,card in ipairs(cards(hand(seat))) do
                if card.item then counts[card.item]=(counts[card.item] or 0)+1 end
            end
        end
        return inventory
    end
    local function inHand(guid,seat)
        for _,entry in ipairs(cards(hand(seat))) do if entry.guid==guid then return true end end
        return false
    end
    local function inside(position,transform)
        local delta={x=position.x-transform.position.x,y=position.y-transform.position.y,z=position.z-transform.position.z}
        local function projection(axis) return math.abs(delta.x*axis.x+delta.y*axis.y+delta.z*axis.z) end
        return projection(transform.right)<=transform.scale.x/2 and
            projection(transform.up)<=transform.scale.y/2 and projection(transform.forward)<=transform.scale.z/2
    end
    local function locate(guid)
        local object=env.getObjectFromGUID(guid)
        if object then return object end
        object=remainders[guid]
        if object and not object.isDestroyed() and object.getGUID()==guid then return object end
        for _,container in ipairs(env.getAllObjects()) do
            if container.tag=='Deck' then
                for _,entry in ipairs(container.getObjects()) do
                    if entry.guid==guid then return nil,container end
                end
            end
        end
    end
    local function current(g,a) return generation==g and attempt==a and pending~=nil end
    local function lock(object,freeze)
        if not object or not pending then return end
        local guid=object.getGUID()
        for _,entry in ipairs(pending.locks) do
            if entry.guid==guid then if freeze~=false then object.setLock(true) end;return end
        end
        pending.locks[#pending.locks+1]={guid=guid,locked=object.getLock(),interactable=object.interactable~=false}
        object.interactable=false;if freeze~=false then object.setLock(true) end
    end
    local function release(journal)
        for _,entry in ipairs(journal and journal.locks or {}) do
            local object=env.getObjectFromGUID(entry.guid)
            if object then object.setLock(entry.locked);object.interactable=entry.interactable end
        end
        remainders={}
    end
    local function poll(g,a,check,done,failed,remaining)
        if not current(g,a) then return end
        local ok,value=pcall(check)
        if ok and value then done();return end
        if remaining<=0 then failed(ok and 'receipt_timeout' or tostring(value));return end
        env.Wait.time(function() poll(g,a,check,done,failed,remaining-0.1) end,0.1)
    end
    local function extract(entry,index,g,a,done,failed)
        if not current(g,a) then return end
        local object,container=locate(entry.guid)
        local function obsolete(card)
            if g>=lastResetGeneration then return false end
            -- Native extraction can finish after the scenario has deleted its old cards.
            if card and not card.isDestroyed() then card.destruct() end
            return true
        end
        local function taken(card)
            if obsolete(card) or not current(g,a) then return end
            env.Wait.frames(function()
                if obsolete(card) or not current(g,a) then return end
                local ok,err=pcall(function()
                    if not card or card.getGUID()~=entry.guid or byName[card.getName()]~=entry.item then error('card_changed') end
                    lock(card);card.setPosition({x=10+index*0.35,y=6,z=0});done(card)
                end)
                if not ok then failed(tostring(err)) end
            end,2)
        end
        local ok,err=pcall(function()
            if object then taken(object)
            elseif container then
                lock(container)
                local extracted=container.takeObject({guid=entry.guid,position={10+index*0.35,6,0},smooth=false,callback_function=taken})
                if current(g,a) and extracted then lock(extracted,false) end
                local remainder=container.remainder
                if remainder then remainders[remainder.getGUID()]=remainder end
            else error('missing_card_'..entry.guid) end
        end)
        if not ok then failed(tostring(err)) end
    end
    local function received(entry,target)
        local object,container=locate(entry.guid)
        local holder=object or container
        if not holder then return false end
        if not inHand(entry.guid,target) then return false end
        if not inside(holder.getPosition(),env.Player[target].getHandTransform(1)) then return false end
        if object then if byName[object.getName()]~=entry.item then return false end
        elseif container then
            local found=false
            for _,card in ipairs(cards({container})) do if card.guid==entry.guid and card.item==entry.item then found=true end end
            if not found then return false end
        else return false end
        return true
    end
    local function waitReceipt(entry,target,g,a,done,failed)
        local previous,holderGuid,stable=nil,nil,0
        poll(g,a,function()
            if not received(entry,target) then previous=nil;stable=0;return false end
            local object,container=locate(entry.guid);local holder=object or container
            local position,guid=holder.getPosition(),holder.getGUID()
            if previous and holderGuid==guid and math.abs(position.x-previous.x)<=0.03 and
                math.abs(position.y-previous.y)<=0.03 and math.abs(position.z-previous.z)<=0.03 then
                stable=stable+1
            else stable=0 end
            previous={x=position.x,y=position.y,z=position.z};holderGuid=guid
            return stable>=2
        end,done,failed,3)
    end
    local function send(entry,card,target,g,a,done,failed)
        local ok,err=pcall(function()
            card.setLock(false)
            -- Native hand entry ignores cards with interaction disabled.
            card.interactable=true;card.use_hands=true;card.deal(1,target,1)
        end)
        if not ok then failed(tostring(err));return end
        waitReceipt(entry,target,g,a,done,failed)
    end
    local function interrupted(reason)
        if not pending then return end
        attempt=attempt+1;busy=false;blocked=reason;pending.error=reason;pending.phase='interrupted'
        for _,entry in ipairs(pending.cards) do notify(entry.from,'Recovery required: '..reason) end
        render()
    end
    rollback=function(reason)
        if not pending then return end
        attempt=attempt+1;local g,a=generation,attempt
        busy=true;blocked=nil;pending.phase='rollback';pending.error=reason
        env.Wait.time(function() if current(g,a) then interrupted('recovery_timeout') end end,math.max(15,#pending.cards))
        local index,errors=1,{}
        local function nextCard()
            if not current(g,a) then return end
            local entry=pending.cards[index]
            if not entry then
                if #errors>0 then interrupted(table.concat(errors,'; '));return end
                local journal=pending;pending=nil;busy=false;blocked=nil;release(journal)
                if journal.actor then notify(journal.actor,'Trade was not committed; cards restored.') end
                reconcile();render();return
            end
            local this=index;index=index+1
            local function failed(err) errors[#errors+1]=err;nextCard() end
            if received(entry,entry.from) then waitReceipt(entry,entry.from,g,a,nextCard,failed)
            else extract(entry,this,g,a,function(card) send(entry,card,entry.from,g,a,nextCard,failed) end,failed) end
        end
        nextCard()
    end
    local function settle(candidate,journal)
        pending=journal;busy=true;attempt=attempt+1
        local g,a=generation,attempt
        local function failed(reason) if current(g,a) then rollback(reason) end end
        env.Wait.time(function() if current(g,a) then failed('settlement_timeout') end end,math.max(15,#journal.cards))
        local index=1
        local function finish()
            if not current(g,a) then return end
            for _,entry in ipairs(pending.cards) do if not received(entry,entry.to) then failed('receipt_changed');return end end
            candidate.roll=state.roll
            for id,contract in pairs(candidate.contracts) do
                if not state.contracts[id] then contract.acceptedRoll=state.roll end
            end
            local completed=pending;state=candidate;pending=nil;busy=false;blocked=nil;release(completed)
            window(completed.actor).activityAck=true
            notify(completed.actor,'Done',true);reconcile();render()
        end
        local function deliverNext()
            if not current(g,a) then return end
            local entry=pending.cards[index]
            if not entry then finish();return end
            index=index+1
            local card=env.getObjectFromGUID(entry.guid)
            if not card then failed('staged_card_missing');return end
            send(entry,card,entry.to,g,a,deliverNext,failed)
        end
        local function stageNext()
            if not current(g,a) then return end
            local entry=pending.cards[index]
            if not entry then pending.phase='delivering';index=1;deliverNext();return end
            local this=index;index=index+1
            extract(entry,this,g,a,function() stageNext() end,failed)
        end
        for _,entry in ipairs(pending.cards) do
            if not inHand(entry.guid,entry.from) then failed('inventory_changed');return end
        end
        -- Lock every source before the first asynchronous extraction.
        for _,entry in ipairs(pending.cards) do local o,c=locate(entry.guid);lock(o or c) end
        stageNext()
    end
    reconcile=function()
        if not ready or busy or pending or blocked then return end
        local inventory=R.snapshot()
        local candidate,_,result=Exchange.propose(state,nil,{type='reconcile'},inventory)
        if not candidate then blocked='refresh_failed';render();return end
        local changed=not same(state,candidate) or not same(lastInventory,inventory)
        state=candidate;lastInventory=inventory
        if changed then render() end
    end
    function R.dispatch(actor,command)
        local errorCode=not ready and 'loading' or (blocked and 'recovery_required' or (busy and 'busy'))
        if errorCode then notify(actor,errorCode);render();return {ok=false,error=errorCode} end
        if not seatSet[actor] then return {ok=false,error='invalid_actor'} end
        local inventory=R.snapshot()
        local candidate,transfers,result=Exchange.propose(state,actor,command,inventory)
        if not candidate then notify(actor,result.error);reconcile();render();return result end
        if #transfers==0 then
            state=candidate;window(actor).activityAck=true
            if command.type=='post' then
                window(actor).trade={kind='post',tradeKind=command.kind,give={},receive={}}
                notify(actor,'Posted #'..result.id,true)
            else notify(actor,'Done',true) end
            reconcile();render();return result
        end
        local journal={phase='staging',actor=actor,cards={},locks={}}
        local selected={}
        for _,transfer in ipairs(transfers) do
            local count=0
            for _,entry in ipairs(cards(hand(transfer.from))) do
                if entry.item==transfer.item and not selected[entry.guid] then
                    selected[entry.guid]=true;count=count+1
                    local payment={guid=entry.guid,item=entry.item,from=transfer.from,to=transfer.to}
                    journal.cards[#journal.cards+1]=payment
                    if count==transfer.quantity then break end
                end
            end
            if count~=transfer.quantity then notify(actor,'inventory_changed');reconcile();render();return {ok=false,error='inventory_changed'} end
        end
        settle(candidate,journal);render();return result
    end
    function R.recover(actor)
        if not pending or busy or not seatSet[actor] then return end
        local allowed=false
        for _,entry in ipairs(pending.cards) do if actor==entry.from or actor==entry.to then allowed=true end end
        if allowed then rollback('recovery_retry') end
    end
    function R.allowAction(targets)
        if not pending then return true end
        local protected={}
        for _,entry in ipairs(pending.cards) do protected[entry.guid]=true end
        for _,entry in ipairs(pending.locks or {}) do protected[entry.guid]=true end
        for _,object in ipairs(targets or {}) do
            if protected[object.getGUID()] then return false end
            for _,entry in ipairs(cards({object})) do if protected[entry.guid] then return false end end
        end
        return true
    end
    function R.changed()
        if debounce then return end
        debounce=true;local g=generation
        env.Wait.time(function() if generation~=g then return end;debounce=false;reconcile() end,0.25)
    end
    function R.diceRolled(parameters)
        if unrestored or blocked=='invalid_saved_exchange' or type(parameters)~='table' or
            type(parameters.iResult)~='number' or parameters.iResult<=0 then return end
        local candidate=Exchange.propose(state,nil,{type='roll'},{})
        if candidate then state=candidate;render() end
    end
    function R.save(legacy)
        local data=env.JSON.decode(legacy or '{}') or {}
        data.capcat_exchange=copy(unrestored) or {schemaVersion=state.schemaVersion,state=copy(state),pending=copy(pending)}
        return env.JSON.encode(data)
    end
    function R.reset()
        generation=generation+1;lastResetGeneration=generation;attempt=attempt+1;release(pending)
        pending=nil;busy=false;blocked=nil;ready=true;debounce=false;lastInventory=nil;unrestored=nil
        state=Exchange.propose(nil,nil,{type='reset'},{})
        windows={};sharedMarket.market.pages={};render()
    end
    function R.load(saved)
        generation=generation+1;attempt=attempt+1;ready=false;busy=false;blocked=nil;pending=nil;windows={};sharedMarket.market.pages={};unrestored=nil
        state=Exchange.propose(nil,nil,{type='reset'},{})
        local ok,data=pcall(env.JSON.decode,saved or '')
        local payload=ok and data and data.capcat_exchange
        if payload then
            local restored = nil
            if type(payload)=='table' and type(payload.state)=='table' and payload.schemaVersion==payload.state.schemaVersion then
                restored=Exchange.restore(payload.state)
            end
            if not restored then blocked='unsupported_saved_exchange';unrestored=copy(payload)
            else state=restored;pending=copy(payload.pending) end
        elseif not ok then blocked='invalid_saved_exchange' end
        if timer then env.Wait.stop(timer) end
        timer=env.Wait.time(function() reconcile() end,1,-1)
        local g=generation
        local function handsRestored()
            local hands={}
            for _,seat in ipairs(seats) do
                local player=env.Player[seat]
                if player and player.getHandCount()>0 then
                    local registered={}
                    for _,object in ipairs(hand(seat)) do registered[object.getGUID()]=true end
                    hands[#hands+1]={transform=player.getHandTransform(1),registered=registered}
                end
            end
            for _,object in ipairs(env.getAllObjects()) do
                if object.tag=='Card' or object.tag=='Deck' then
                    if object.spawning then return false end
                    local resource=false
                    for _,card in ipairs(cards({object})) do if card.item then resource=true;break end end
                    if resource then
                        if object.loading_custom then return false end
                        if object.use_hands~=false then
                            for _,h in ipairs(hands) do
                                if inside(object.getPosition(),h.transform) and not h.registered[object.getGUID()] then return false end
                            end
                        end
                    end
                end
            end
            return true
        end
        local function waitForHands()
            if generation~=g then return end
            if not handsRestored() then env.Wait.time(waitForHands,0.25);return end
            ready=true
            if pending then rollback('reload_recovery') elseif not blocked then reconcile() end
            render()
        end
        env.Wait.frames(waitForHands,2)
        render()
    end

    local palette={ink='#493829',muted='#7B6850',paper='#F3E8CF',accent='#8B602F',
        wood='#38633D',brick='#A34F36',sheep='#6D843E',wheat='#AA812B',ore='#64716D'}
    local seatColors={Orange='#E88A31',Red='#C3483E',White='#FFFFFF',Purple='#965DB0',Blue='#3B74B8',Green='#4C8A55'}
    local readinessColors={red='#AA4336',yellow='#9C7724',green='#3D7047',complete=palette.muted,cancelled=palette.muted}
    local uiMounted,attributes,handlers=false,{},{}
    local rowCount,cellCount,slots=24,6,12
    local draftId=0
    local mount,renderEditor,renderMarket=nil,nil,nil
    local function set(id,key,value)
        value=tostring(value);attributes[id]=attributes[id] or {}
        if attributes[id][key]~=value then env.UI.setAttribute(id,key,value);attributes[id][key]=value end
    end
    local function callback(seat,fn,key)
        local token=nil
        if key then token='capcat_adjust_'..seat..'_'..key else actionId=actionId+1;token='capcat_action_'..actionId end
        handlers[#handlers+1]=token;actions[token]={seat=seat,fn=fn}
        env[token]=function(player,value) R.click(player,value,token) end
        return token
    end
    local function bind(id,seat,fn,key,changed)
        set(id,changed and 'onValueChanged' or 'onClick',callback(seat,fn,key)..(changed and '(selectedIndex)' or ''))
    end
    local function text(value,color,width,size) return {tag='Text',value=value,color=color or palette.ink,width=width,fontSize=size} end
    local function button(label,fn,width,selected,tooltip)
        return {tag='Button',value=label,fn=fn,width=width or 96,selected=selected,tooltip=tooltip}
    end
    local function row(rows,cells,height) rows[#rows+1]={cells=cells,height=height or 26} end
    local function line(rows,value,color,height) row(rows,{text(value,color)},height or 24) end
    local function title(item) return item:sub(1,1):upper()..item:sub(2) end
    local function playerName(seat)
        local player=env.Player[seat];local name=player and player.steam_name
        return type(name)=='string' and name~='' and name:gsub('[<>]','') or seat
    end
    local function playerChip(seat)
        return '<color='..seatColors[seat]..'>■</color> '..playerName(seat)
    end
    local function playerIdentity(seat)
        local name=playerName(seat)
        return name==seat and seat or name..' · '..seat
    end
    local function playerText(seat,width,suffix)
        local cell=text(playerChip(seat)..(suffix or ''),palette.ink,width,13)
        cell.tooltip=playerIdentity(seat);return cell
    end
    local function participantText(from,to,width)
        local cell=text(playerChip(from)..' → '..playerChip(to),palette.ink,width,13)
        cell.tooltip=playerIdentity(from)..' → '..playerIdentity(to);return cell
    end
    local function timing(when) return when=='future' and 'Future' or 'Now' end
    local function bundleText(value)
        local parts={}
        for _,when in ipairs({'immediate','future'}) do
            for _,item in ipairs(items) do if value[when][item] then parts[#parts+1]=value[when][item]..' '..item..' '..timing(when) end end
        end
        return #parts>0 and table.concat(parts,', ') or 'Nothing'
    end
    local function termsText(terms,display)
        local participant=display and playerChip or playerIdentity
        if terms.legs then
            local parts={};for _,leg in ipairs(terms.legs) do parts[#parts+1]=participant(leg.from)..' → '..participant(leg.to)..': '..bundleText(leg.items) end
            return table.concat(parts,'\n')
        elseif terms.kind=='closed' then return participant(terms.owner)..' offers '..bundleText(terms.give)..'\nRequests '..bundleText(terms.receive) end
        return participant(terms.owner)..(terms.kind=='open_sell' and ' offers ' or ' requests ')..bundleText(terms.bundle)
    end
    local function kindLabel(value) return ({closed='Closed',open_sell='Open sell',open_buy='Open buy'})[value] end
    local function submit(seat,command) window(seat).message='';return R.dispatch(seat,command) end
    local function newRow(item,quantity,when)
        draftId=draftId+1;return {id=draftId,item=item or 'wood',quantity=quantity or 1,timing=when or 'immediate'}
    end
    local function rowsFrom(basket,zero)
        local result={}
        for _,when in ipairs({'immediate','future'}) do for _,item in ipairs(items) do
            if basket[when][item] then result[#result+1]=newRow(item,zero and 0 or basket[when][item],when) end
        end end
        return result
    end
    local function context(seat)
        local w=window(seat)
        if w.form then return w.form end
        if not w.trade then w.trade={kind='post',tradeKind='closed',give={},receive={}} end
        return w.trade
    end
    local function readRows(rows)
        local result={}
        for _,entry in ipairs(rows) do if entry.quantity>0 then result[#result+1]={item=entry.item,quantity=entry.quantity,timing=entry.timing} end end
        return result
    end
    local function pagination(rows,seat,entries,size,draw,empty)
        local w=window(seat);local pages=math.max(1,math.ceil(#entries/size));w.page=math.max(1,math.min(w.page,pages))
        if #entries==0 then line(rows,empty or 'Nothing here',palette.muted);return end
        for i=(w.page-1)*size+1,math.min(w.page*size,#entries) do draw(rows,entries[i]) end
        if pages>1 then row(rows,{button('Previous',function() w.page=math.max(1,w.page-1);render() end),
            text(w.page..' / '..pages,palette.muted,90),button('Next',function() w.page=math.min(pages,w.page+1);render() end)}) end
    end
    local function marketData(seat,projection,display)
        local w=display or window(seat);w.market=w.market or {resource='all',spot=true,future=true,pages={}}
        local public={contracts={},listings={}}
        for _,listing in ipairs(projection.listings) do public.listings[#public.listings+1]=listing end
        for _,contract in ipairs(projection.contracts) do
            local record={id=contract.id,kind=contract.kind,listing=contract.listing,acceptedRoll=contract.acceptedRoll,status=contract.status,legs={}}
            for i,leg in ipairs(contract.legs) do record.legs[i]={from=leg.from,to=leg.to,items=copy(leg.items)} end
            public.contracts[#public.contracts+1]=record
        end
        return Market.project(public,w.market)
    end
    local function listingAction(seat,l)
        local w=window(seat)
        if seat==l.owner then return button('Cancel',function() submit(seat,{type='cancel',listing=l.id,revision=l.revision}) end)
        elseif l.kind=='closed' then return button('Accept',function() submit(seat,{type='accept',listing=l.id,revision=l.revision}) end,96,true,'Accept the full trade') end
        return button('Bid',function()
            w.form={kind='bid',listing=copy(l),give=rowsFrom(l.bundle),receive={}};w.tab='compose';w.page=1
            for _,b in ipairs(Exchange.view(state,seat,R.snapshot()).bids) do if b.owner==seat and b.listing==l.id then
                w.form.give=rowsFrom(l.bundle,true)
                for _,entry in ipairs(w.form.give) do entry.quantity=b.fixed[entry.timing][entry.item] or 0 end
                w.form.receive=rowsFrom(b.consideration)
            end end
            render()
        end,96,true,'Make or revise a bid')
    end
    local function listingRow(rows,seat,l)
        row(rows,{playerText(l.owner,180),text(kindLabel(l.kind)..' #'..l.id,palette.accent)})
        if l.kind=='closed' then line(rows,'Offers '..bundleText(l.give));line(rows,'Wants '..bundleText(l.receive))
        else line(rows,(l.kind=='open_sell' and 'Offers ' or 'Wants ')..bundleText(l.bundle)) end
        row(rows,{listingAction(seat,l)})
    end
    local function striped(rows,first)
        local color=first%2==0 and '#E9DABD' or '#EEE2C9'
        for i=first,#rows do rows[i].color=color end
    end
    local function coloredTerms(basket,width)
        local item=next(basket.immediate) or next(basket.future)
        return text(bundleText(basket),item and palette[item] or palette.ink,width,13)
    end
    local function activityListing(rows,seat,l)
        local first=#rows+1
        row(rows,{playerText(l.owner,180),text((l.kind=='closed' and 'Fixed trade' or kindLabel(l.kind))..' #'..l.id,palette.muted,200,12),listingAction(seat,l)},28)
        local offered=l.kind=='open_buy' and text('Negotiable',palette.muted,280,13) or coloredTerms(l.kind=='closed' and l.give or l.bundle,280)
        local requested=l.kind=='open_sell' and text('Negotiable',palette.muted,280,13) or coloredTerms(l.kind=='closed' and l.receive or l.bundle,280)
        offered.value='<color=#A34F36>↗</color> '..offered.value;offered.tooltip='You give · '..(l.kind=='open_buy' and 'Negotiable' or bundleText(l.kind=='closed' and l.give or l.bundle))
        requested.value='<color=#38633D>↙</color> '..requested.value;requested.tooltip='You receive · '..(l.kind=='open_sell' and 'Negotiable' or bundleText(l.kind=='closed' and l.receive or l.bundle))
        row(rows,{offered,requested},48);striped(rows,first)
    end
    local function bidRow(rows,seat,b,projection)
        local listing=nil;for _,l in ipairs(projection.listings) do if l.id==b.listing then listing=l end end
        if not listing then return end
        local first=#rows+1
        row(rows,{playerText(b.owner,180),text((b.owner==seat and 'Your bid' or 'Offer')..' #'..b.id..' · Trade #'..listing.id,palette.muted,nil,12)},28)
        local offers=listing.kind=='open_sell' and b.consideration or b.fixed
        local wants=listing.kind=='open_sell' and b.fixed or b.consideration
        if b.owner~=seat then offers,wants=wants,offers end
        local give,receive=coloredTerms(offers,280),coloredTerms(wants,280)
        give.value='<color=#A34F36>↗</color> '..give.value;give.tooltip='You give · '..bundleText(offers)
        receive.value='<color=#38633D>↙</color> '..receive.value;receive.tooltip='You receive · '..bundleText(wants)
        row(rows,{give,receive},48)
        if seat==listing.owner then row(rows,{button('Accept',function() submit(seat,{type='accept',listing=listing.id,revision=listing.revision,bid=b.id,bidRevision=b.revision}) end,80,true,'Accept bid'),
            button('Deny',function() submit(seat,{type='deny',bid=b.id,revision=b.revision}) end,76)})
        else row(rows,{button('Withdraw',function() submit(seat,{type='withdraw',bid=b.id,revision=b.revision}) end,90),listingAction(seat,listing)}) end
        striped(rows,first)
    end
    local function contractRow(rows,seat,c)
        local w=window(seat);local first=#rows+1;local returnTab=w.tab
        row(rows,{text('#'..c.id..' · '..c.status,palette.accent,160,12),
            text('Roll '..c.acceptedRoll,palette.muted,320,12),
            button('Details',function() w.history=c.id;w.returnTab=returnTab;w.tab='history';w.page=1;render() end,76)},28)
        local terms={};local controls={}
        for index,leg in ipairs(c.legs) do
            local amounts,hints={},{}
            for _,item in ipairs(items) do
                local quantity=leg.remaining.future[item]
                if quantity then
                    local readiness=leg.readiness and leg.readiness.future[item]
                    amounts[#amounts+1]=(readiness and '<color='..readinessColors[readiness]..'>●</color> ' or '')..quantity..' '..item
                    hints[#hints+1]=quantity..' '..item..' Future'..(readiness and ' · '..readiness or '')
                end
            end
            local quantities=text(playerChip(leg.from)..' → '..playerChip(leg.to)..'\n'..(#amounts>0 and table.concat(amounts,'   ') or 'Settled'),#amounts>0 and palette.ink or palette.muted,280,12)
            quantities.tooltip=playerIdentity(leg.from)..' → '..playerIdentity(leg.to)..'\n'..table.concat(hints,'\n')
            terms[#terms+1]=quantities
            if leg.canDeliver then
                controls[#controls+1]=button('Deliver',function()
                    w.form={kind='deliver',contract=c.id,index=index,leg=copy(leg),give=rowsFrom({immediate={},future=leg.remaining.future},true),receive={}}
                    w.tab='compose';render()
                end,76,true,'Choose delivery')
                controls[#controls+1]=button('Available',function() submit(seat,{type='deliver',contract=c.id,leg=index,available=true}) end,84,false,'Deliver available')
            end
        end
        row(rows,terms,52)
        local participant=c.legs[1].from==seat or c.legs[2].from==seat
        if participant and c.status=='Pending' then
            if c.cancellation and c.cancellation.by==seat then
                controls[#controls+1]=button('Withdraw',function() submit(seat,{type='withdraw_cancellation',contract=c.id,revision=c.revision}) end,84)
                controls[#controls+1]=text('Cancellation requested',palette.muted,nil,12)
            else
                controls[#controls+1]=button(c.cancellation and 'Confirm cancel' or 'Cancel future',function()
                    submit(seat,{type='cancel_future',contract=c.id,revision=c.revision})
                end,106,false,'Cancel all remaining futures. Both participants must agree.')
                if c.cancellation then controls[#controls+1]=text(playerName(c.cancellation.by)..' requested cancellation',palette.muted,nil,12) end
            end
        end
        if #controls>0 then row(rows,controls,28) end
        striped(rows,first)
    end
    local function contractDetails(rows,seat,projection)
        local w=window(seat);local contract=nil
        for _,c in ipairs(projection.contracts) do if c.id==w.history then contract=c end end
        if not contract then line(rows,'Contract unavailable',palette.muted);return end
        line(rows,'#'..contract.id..' · '..contract.status..' · Roll '..contract.acceptedRoll,palette.accent)
        local records={}
        for _,leg in ipairs(contract.legs) do
            row(rows,{participantText(leg.from,leg.to)},26)
            line(rows,bundleText(leg.items),palette.ink,56)
            if next(leg.cancelled or {}) then line(rows,'Cancelled · '..bundleText({immediate={},future=leg.cancelled}),palette.muted,40) end
            for _,delivery in ipairs(leg.deliveries) do records[#records+1]={id=delivery.id,from=leg.from,to=leg.to,items=delivery.items} end
        end
        table.sort(records,function(a,b) return tonumber(a.id)<tonumber(b.id) end)
        line(rows,'Deliveries',palette.accent)
        pagination(rows,seat,records,4,function(r,d)
            row(r,{participantText(d.from,d.to,190),text(bundleText(d.items))},40)
        end,'No deliveries')
        row(rows,{button('Back',function() w.tab=w.returnTab or 'ledger';w.page=1;render() end,76)})
    end
    local function impliedPrice(price,estimated,format)
        return (estimated and '≈' or '')..string.format(format or '%.2f',price)..' gold'
    end
    local function priceSummary(observations)
        local prices={}
        for _,point in ipairs(observations) do
            prices[#prices+1]=title(point.item)..' '..timing(point.timing)..' '..impliedPrice(point.price,point.estimated)
        end
        if #prices>0 then return table.concat(prices,' · ') end
    end
    local function resourceHistory(rows,seat,projection)
        local w=window(seat);local data=marketData(seat,projection)
        row(rows,{text((data.resource=='all' and 'All resources' or title(data.resource))..' history',palette.accent),button('Back',function() w.tab='market';render() end,76)})
        for _,entry in ipairs(data.history.rows) do
            row(rows,{text('#'..entry.contract..' · '..entry.status..' · Roll '..entry.roll,palette.accent),button('Details',function()
                w.history=entry.contract;w.returnTab='resource_history';w.tab='history';w.page=1;render()
            end,76)})
            local terms=text(termsText(entry.terms,true),palette.ink,nil,12);terms.tooltip=termsText(entry.terms);row(rows,{terms},48)
            local prices=priceSummary(entry.observations)
            if prices then line(rows,prices,palette.muted) end
        end
        if data.history.total==0 then line(rows,'No trades',palette.muted) end
        if data.history.pages>1 then row(rows,{
            button('Previous',function() w.market.historyPage=math.max(1,data.history.page-1);render() end,80),
            text(data.history.page..' / '..data.history.pages,palette.muted,80),
            button('Next',function() w.market.historyPage=math.min(data.history.pages,data.history.page+1);render() end,80)}) end
    end
    local function body(seat,projection)
        local rows={};local w=window(seat)
        if w.tab=='compose' then return rows
        elseif w.tab=='detail' then listingRow(rows,seat,w.detail);row(rows,{button('Back',function() w.tab='market';render() end)})
        elseif w.tab=='ledger' then
            local entries={};local completed=0
            for _,c in ipairs(projection.contracts) do
                if c.status~='Pending' then completed=completed+1 end
                if (c.status~='Pending')==(w.completed==true) then entries[#entries+1]=c end
            end
            row(rows,{button('Active',function() w.completed=false;w.page=1;render() end,76,not w.completed),
                button('Completed',function() w.completed=true;w.page=1;render() end,96,w.completed),
                text(w.completed and completed..' completed' or #entries..' active',palette.muted,nil,12)})
            pagination(rows,seat,entries,5,function(r,c) contractRow(r,seat,c) end,w.completed and 'No completed trades' or 'No outstanding futures')
        elseif w.tab=='history' then contractDetails(rows,seat,projection)
        elseif w.tab=='resource_history' then resourceHistory(rows,seat,projection)
        elseif w.tab=='activity' then
            local entries={}
            for _,id in ipairs(w.recentContracts or {}) do
                for _,c in ipairs(projection.contracts) do if c.id==id then entries[#entries+1]={contract=c} end end
            end
            for _,b in ipairs(projection.bids) do entries[#entries+1]={bid=b} end
            for _,l in ipairs(projection.listings) do if l.owner==seat then entries[#entries+1]={listing=l} end end
            line(rows,'Recent updates · Offers & bids',palette.muted,22)
            pagination(rows,seat,entries,5,function(r,e)
                if e.contract then w.activityUpdates['contract_'..e.contract.id]=nil;contractRow(r,seat,e.contract)
                elseif e.bid then w.activityUpdates['bid_'..e.bid.id]=nil;bidRow(r,seat,e.bid,projection)
                else w.activityUpdates['listing_'..e.listing.id]=nil;activityListing(r,seat,e.listing) end
            end,'No offers or bids')
        end
        return rows
    end
    renderEditor=function(seat)
        local w=window(seat);local d=context(seat);local p='capcat_'..seat..'_edit_'
        set(p..'title','text',d.kind=='bid' and 'Bid · '..playerName(d.listing.owner)..' #'..d.listing.id or (d.kind=='deliver' and 'Deliver · #'..d.contract or 'New trade'))
        set(p..'kinds','active',d.kind=='post')
        for _,kind in ipairs({'closed','open_sell','open_buy'}) do
            set(p..kind,'colors',d.tradeKind==kind and '#8B602F|#A77840|#70502B|#DACFB8' or '#E1CFAC|#D4BA89|#BDA176|#DACFB8')
            set(p..kind,'textColor',d.tradeKind==kind and '#FFF9EB' or palette.ink)
            bind(p..kind,seat,function() d.tradeKind=kind;render() end)
        end
        local both=d.kind=='bid' or (d.kind=='post' and d.tradeKind=='closed')
        for _,side in ipairs({'give','receive'}) do
            local left=side=='give';local visible=left or both;set(p..side,'active',visible)
            if visible then
                local fixed=left and d.kind~='post';local entries=d[side]
                local label=left and 'Offer' or 'Request'
                if d.kind=='bid' then label=left and (d.listing.kind=='open_sell' and 'Receive' or 'Deliver') or (d.listing.kind=='open_sell' and 'Offer' or 'Request')
                elseif d.kind=='deliver' then label='Future delivery'
                elseif left and d.tradeKind=='open_buy' then label='Request' end
                set(p..side..'_label','text',label);set(p..side..'_add','active',not fixed)
                d.pages=d.pages or {};local pages=math.max(1,math.ceil(#entries/slots));local index=math.max(1,math.min(d.pages[side] or 1,pages));d.pages[side]=index
                set(p..side..'_page','text',index..' / '..pages);set(p..side..'_page','active',pages>1)
                for _,direction in ipairs({'prev','next'}) do
                    local delta=direction=='prev' and -1 or 1
                    set(p..side..'_'..direction,'active',pages>1);set(p..side..'_'..direction,'interactable',delta<0 and index>1 or delta>0 and index<pages)
                    bind(p..side..'_'..direction,seat,function() d.pages[side]=index+delta;render() end)
                end
                bind(p..side..'_add',seat,function() if not fixed then entries[#entries+1]=newRow();d.pages[side]=math.ceil(#entries/slots);render() end end)
                local visibleRows=math.min(slots,#entries-(index-1)*slots)
                set(p..side..'_content','height',math.max(4,visibleRows*32+4))
                local scrollKey=tostring(d)..'/'..index..'/'..visibleRows
                if w[side..'Scroll']~=scrollKey then env.UI.setAttribute(p..side..'_scroll','verticalNormalizedPosition','1');w[side..'Scroll']=scrollKey end
                for slot=1,slots do
                    local entry=entries[(index-1)*slots+slot];local id=p..side..'_slot_'..slot
                    set(id,'active',entry~=nil)
                    if entry then
                        local key='row_'..entry.id..'_';local itemIndex=0
                        for i,item in ipairs(items) do if item==entry.item then itemIndex=i-1 end end
                        set(id..'_resource','value',itemIndex);set(id..'_resource','interactable',not fixed);set(id..'_resource','textColor',palette[entry.item])
                        set(id..'_resource','tooltip','Resource · '..label..' #'..entry.id)
                        bind(id..'_resource',seat,function(value)
                            local chosen=tonumber(value)
                            if not fixed and chosen and chosen==math.floor(chosen) and items[chosen+1] then entry.item=items[chosen+1];render() end
                        end,key..'resource',true)
                        set(id..'_count','text',entry.quantity);set(id..'_count','color',entry.quantity==0 and palette.muted or palette.ink)
                        set(id..'_minus','interactable',entry.quantity>0)
                        for _,direction in ipairs({'minus','plus'}) do
                            local delta=direction=='plus' and 1 or -1
                            set(id..'_'..direction,'tooltip',(delta>0 and 'Increase ' or 'Decrease ')..title(entry.item)..' · '..label)
                            bind(id..'_'..direction,seat,function() entry.quantity=math.max(0,entry.quantity+delta);render() end,key..direction)
                        end
                        set(id..'_when','text',timing(entry.timing));set(id..'_when','interactable',not fixed)
                        bind(id..'_when',seat,function() if not fixed then entry.timing=entry.timing=='future' and 'immediate' or 'future';render() end end,key..'when')
                        set(id..'_remove','active',not fixed)
                        bind(id..'_remove',seat,function()
                            if not fixed then for i,r in ipairs(entries) do if r.id==entry.id then table.remove(entries,i);break end end;render() end
                        end,key..'remove')
                    end
                end
            end
        end
        set(p..'submit','text',d.kind=='post' and 'Post' or (d.kind=='bid' and 'Bid' or 'Deliver'))
        bind(p..'submit',seat,function()
            if d.kind=='post' then
                local cmd={type='post',kind=d.tradeKind}
                if d.tradeKind=='closed' then cmd.give=readRows(d.give);cmd.receive=readRows(d.receive) else cmd.bundle=readRows(d.give) end
                submit(seat,cmd)
            elseif d.kind=='bid' then submit(seat,{type='bid',listing=d.listing.id,revision=d.listing.revision,fixed=readRows(d.give),consideration=readRows(d.receive)})
            else
                local quantities={};for _,entry in ipairs(d.give) do if entry.quantity>0 then quantities[entry.item]=entry.quantity end end
                submit(seat,{type='deliver',contract=d.contract,leg=d.index,items=quantities})
            end
        end)
        set(p..'available','active',d.kind=='deliver')
        if d.kind=='deliver' then bind(p..'available',seat,function() submit(seat,{type='deliver',contract=d.contract,leg=d.index,available=true}) end) end
    end
    local function chooseButton(id,selected,write)
        local set=write or set
        set(id,'colors',selected and '#8B602F|#A77840|#70502B|#DACFB8' or '#E1CFAC|#D4BA89|#BDA176|#DACFB8')
        set(id,'textColor',selected and '#FFF9EB' or palette.ink)
    end
    local function showBasket(id,basket,write)
        local set=write or set
        local empty=true
        for _,item in ipairs(items) do
            local now,future=basket.immediate[item],basket.future[item]
            set(id..'_'..item,'active',now~=nil or future~=nil)
            if now or future then
                empty=false
                local value=now and tostring(now) or ''
                if future then value=value..(now and '\n' or '')..future..'<size=9>F</size>' end
                set(id..'_'..item..'_quantity','text',value)
                set(id..'_'..item,'tooltip',title(item)..' · '..(now or 0)..' Now · '..(future or 0)..' Future')
            end
        end
        set(id..'_empty','active',empty)
    end
    renderMarket=function(seat,projection,screen)
        local w=screen and sharedMarket or window(seat)
        local p=screen and 'capcat_public_' or 'capcat_'..seat..'_'
        local set,bind=set,bind
        if screen then
            set=function(id,key,value)
                value=tostring(value);screenAttributes[id]=screenAttributes[id] or {}
                if screenAttributes[id][key]~=value then screen.UI.setAttribute(id,key,value);screenAttributes[id][key]=value end
            end
            bind=function(id,_,fn)
                if id:match('_book_%w+_prev$') or id:match('_book_%w+_next$') then
                    screenActions[id]=fn;set(id,'onClick','Global/capcatScreenClick')
                end
            end
        end
        local function choose(id,selected) chooseButton(id,selected,set) end
        local function drawBasket(id,value) showBasket(id,value,set) end
        local data=marketData(seat,projection,w);local options=w.market
        local combined=data.resource=='all'
        set(p..'book_closed','active',combined)
        set(p..'advanced','preferredHeight',combined and 580 or 400)
        if not screen then
            bind(p..'market_history',seat,function() w.tab='resource_history';options.historyPage=1;render() end)
            local resourceIndex=0;for i=1,#items do if items[i]==options.resource then resourceIndex=i end end
            set(p..'market_resource','value',resourceIndex)
            bind(p..'market_resource',seat,function(value)
                local index=tonumber(value)
                if index and index==math.floor(index) and index>=0 and index<=#items then options.resource=index==0 and 'all' or items[index];options.pages={};options.historyPage=1;render() end
            end,nil,true)
            for _,key in ipairs({'spot','future'}) do
                choose(p..'market_'..key,options[key]);bind(p..'market_'..key,seat,function() options[key]=not options[key];options.pages={};options.historyPage=1;render() end)
            end
        end
        local chart=data.chart;local cp=p..'chart_'
        set(cp..'message','text',chart.message or '');set(cp..'message','active',chart.message~=nil)
        local heading='Implied gold per card'
        if chart.mean then heading=heading..' · Mean '..impliedPrice(chart.mean,chart.estimated) end
        set(cp..'heading','text',heading)
        set(cp..'max','text',string.format('%.2f',chart.max));set(cp..'min','text',string.format('%.2f',chart.min))
        local function y(price) return 14+(price-chart.min)/(chart.max-chart.min)*232 end
        set(cp..'reference','offsetXY','0 '..y(chart.reference))
        local first,last=chart.points[1],chart.points[#chart.points]
        set(cp..'first','text',first and first.roll or '');set(cp..'last','text',last and last.roll or '')
        local previous={}
        for i=1,40 do
            set(cp..'line_'..i,'active',false)
            local point=chart.points[i];local id=cp..'point_'..i;set(id,'active',point~=nil)
            if point then
                local x=first.roll==last.roll and 174 or 26+(point.roll-first.roll)/(last.roll-first.roll)*296
                local itemIndex=1;for n=1,5 do if items[n]==point.item then itemIndex=n end end
                if data.resource=='all' then x=x+(itemIndex-3)*5 end
                x=x+(point.timing=='future' and 2 or -2)
                local py=y(point.price)
                set(id,'offsetXY',(x-14)..' '..(py-14));set(id,'text','')
                for n=1,5 do set(id..'_icon_'..items[n],'active',items[n]==point.item) end
                set(id..'_estimate','active',point.estimated)
                set(id..'_future','active',point.timing=='future')
                local key=point.item..'_'..point.timing;local prior=previous[key]
                if prior then
                    local dx,dy=x-prior.x,py-prior.y
                    local angle=dx==0 and (dy>=0 and 90 or -90) or math.atan(dy/dx)*180/math.pi
                    local length=math.sqrt(dx*dx+dy*dy);local lineId=cp..'line_'..i
                    set(lineId,'active',length>0);set(lineId,'width',length)
                    set(lineId,'offsetXY',((x+prior.x)/2-174)..' '..((py+prior.y)/2-130))
                    set(lineId,'rotation','0 0 '..angle);set(lineId,'color',palette[point.item]..(point.timing=='future' and '77' or 'CC'))
                end
                previous[key]={x=x,y=py}
                local tips={}
                for _,sample in ipairs(chart.points) do if sample.roll==point.roll then
                    tips[#tips+1]='#'..sample.contract..' · Roll '..sample.roll..' · '..sample.quantity..' '..sample.item..' '..timing(sample.timing)..'\n'..
                        'Implied gold per card: '..impliedPrice(sample.price,sample.estimated,'%.17g')..'\n'..termsText(sample.terms)
                end end
                set(id,'tooltip',table.concat(tips,'\n\n'))
                bind(id,seat,function() w.history=point.contract;w.returnTab='market';w.tab='history';w.page=1;render() end)
            end
        end
        for _,section in ipairs({'sells','buys','closed'}) do
            local group=data.book[section];local bp=p..'book_'..section..'_';options.pages[section]=group.page
            set(bp..'label','text',(section=='closed' and 'Closed trades' or title(section))..' · '..group.total)
            for i=1,4 do
                local entry=group.rows[i];local id=bp..'row_'..i;set(id,'active',entry~=nil)
                if entry then
                    set(id,'text','');set(id..'_owner','text',playerChip(entry.owner)..' · #'..entry.listing)
                    local tooltip=termsText(entry.terms)
                    if section=='closed' then
                        local prices=priceSummary(entry.observations)
                        if prices then tooltip=tooltip..'\nImplied gold per card: '..prices end
                        drawBasket(id..'_give',entry.terms.give);drawBasket(id..'_receive',entry.terms.receive)
                    else
                        local basket={immediate={},future={}};basket[entry.timing][entry.item]=entry.quantity
                        drawBasket(id..'_give',basket)
                        local caption=entry.direction=='neutral' and 'No net change' or 'Negotiable'
                        if entry.price~=nil then
                            caption=impliedPrice(entry.price,entry.estimated)
                            tooltip='Implied gold per '..entry.item..': '..impliedPrice(entry.price,entry.estimated,'%.17g')..' · '..timing(entry.timing)..'\n'..tooltip
                        end
                        set(id..'_when','text',timing(entry.timing)..' · '..caption)
                    end
                    set(id,'tooltip',tooltip)
                    local terms=copy(entry.terms)
                    bind(id,seat,function() w.detail=terms;w.tab='detail';render() end)
                end
            end
            set(bp..'page','text',group.page..' / '..group.pages)
            for _,direction in ipairs({'prev','next'}) do
                local delta=direction=='prev' and -1 or 1
                set(bp..direction,'interactable',delta<0 and group.page>1 or delta>0 and group.page<group.pages)
                bind(bp..direction,seat,function() options.pages[section]=group.page+delta;render() end)
            end
        end
    end

    local function notifications(seat,projection)
        local w=window(seat);local current={};local deliverable=0;w.recentContracts=w.recentContracts or {}
        for _,l in ipairs(projection.listings) do if l.owner==seat then current['listing_'..l.id]=copy(l) end end
        for _,b in ipairs(projection.bids) do current['bid_'..b.id]=copy(b) end
        for _,c in ipairs(projection.contracts) do
            if c.legs[1].from==seat or c.legs[2].from==seat then
                local key='contract_'..c.id
                current[key]={revision=c.revision,status=c.status,cancellation=copy(c.cancellation)}
                if w.activitySnapshot and not w.activityAck and not same(current[key],w.activitySnapshot[key]) then
                    for i=#w.recentContracts,1,-1 do if w.recentContracts[i]==c.id then table.remove(w.recentContracts,i) end end
                    table.insert(w.recentContracts,1,c.id)
                end
            end
            local canDeliver=false
            for _,leg in ipairs(c.legs) do if leg.from==seat then
                for _,readiness in pairs(leg.readiness and leg.readiness.future or {}) do
                    if readiness=='green' or readiness=='yellow' then canDeliver=true end
                end
            end end
            if canDeliver then deliverable=deliverable+1 end
        end
        w.activityUpdates=w.activityUpdates or {}
        if w.activitySnapshot and not w.activityAck then
            for key,value in pairs(current) do if not same(value,w.activitySnapshot[key]) then w.activityUpdates[key]=true end end
            for key in pairs(w.activitySnapshot) do if not current[key] then w.activityUpdates[key]=true end end
        end
        if w.open and w.tab=='activity' then
            for key in pairs(w.activityUpdates) do if not current[key] then w.activityUpdates[key]=nil end end
        end
        w.activitySnapshot=current;w.activityAck=nil
        local unread=0;for _ in pairs(w.activityUpdates) do unread=unread+1 end
        return unread,deliverable
    end
    local function escape(value)
        return tostring(value):gsub('&','&amp;'):gsub('<','&lt;'):gsub('>','&gt;'):gsub('"','&quot;')
    end
    local function node(tag,id,attrs,children)
        local parts={'<'..tag};if id then parts[#parts+1]=' id="'..id..'"' end
        for key,value in pairs(attrs or {}) do parts[#parts+1]=' '..key..'="'..escape(value)..'"' end
        parts[#parts+1]='>'..(children or '')..'</'..tag..'>';return table.concat(parts)
    end
    local function label(id,value,width,extra)
        local a={fontSize=13,color=palette.ink,alignment='MiddleLeft',supportRichText=true,minHeight=26,preferredHeight=26,flexibleHeight=0}
        if width then a.minWidth=width;a.preferredWidth=width;a.flexibleWidth=0 else a.flexibleWidth=1 end
        for k,v in pairs(extra or {}) do a[k]=v end
        return node('Text',id,a,escape(value or ''))
    end
    local function control(id,value,width,extra)
        local a={fontSize=13,textColor=palette.ink,colors='#E1CFAC|#D4BA89|#BDA176|#DACFB8',minWidth=width or 96,preferredWidth=width or 96,
            textAlignment='MiddleCenter',flexibleWidth=0,minHeight=26,preferredHeight=26,flexibleHeight=0}
        for k,v in pairs(extra or {}) do a[k]=v end
        return node('Button',id,a,escape(value or ''))
    end
    local function horizontal(id,children,height,extra)
        local a={spacing=4,minHeight=height or 26,preferredHeight=height or 26,flexibleHeight=0,childForceExpandWidth=false,childForceExpandHeight=false}
        for k,v in pairs(extra or {}) do a[k]=v end
        return node('HorizontalLayout',id,a,children)
    end
    local function dropdown(id,count,width,all)
        local options={};if all then options[#options+1]=node('Option',nil,{},'All resources') end;for i=1,count do options[#options+1]=node('Option',nil,{},title(items[i])) end
        return node('Dropdown',id,{minWidth=width,preferredWidth=width,flexibleWidth=0,minHeight=26,preferredHeight=26,flexibleHeight=0,
            height=26,fontSize=13,verticalOverflow='Overflow',horizontalOverflow='Overflow',textAlignment='MiddleLeft',
            textColor=palette.ink,itemTextColor=palette.ink,itemHeight=26,dropdownHeight=(count+(all and 1 or 0))*26,
            dropdownBackgroundColor=palette.paper,itemBackgroundColors='#F3E8CF|#E1CFAC|#D4BA89|#DACFB8',arrowColor=palette.ink,checkColor=palette.accent},table.concat(options))
    end
    local function editorXml(p)
        local sides={}
        for _,side in ipairs({'give','receive'}) do
            local sp=p..'edit_'..side;local rows={}
            for slot=1,slots do
                local id=sp..'_slot_'..slot
                rows[#rows+1]=horizontal(id,dropdown(id..'_resource',#items,106)..
                    control(id..'_minus','−',22)..label(id..'_count','0',32,{alignment='MiddleCenter'})..control(id..'_plus','+',22)..
                    control(id..'_when','Now',52,{tooltip='Delivery timing'})..control(id..'_remove','×',22,{tooltip='Remove component'}),30,{active=false,spacing=2})
            end
            local header=horizontal(nil,label(sp..'_label','',nil,{fontStyle='Bold'})..control(sp..'_add','Add',40,{tooltip='Add component'})..
                control(sp..'_prev','‹',22,{tooltip='Previous components'})..label(sp..'_page','',34,{fontSize=11,alignment='MiddleCenter'})..
                control(sp..'_next','›',22,{tooltip='Next components'}))
            local content=node('VerticalLayout',sp..'_content',{rectAlignment='UpperLeft',offsetXY='0 0',height=4,padding='0 0 2 2',spacing=2,
                childAlignment='UpperLeft',childForceExpandHeight=false,childForceExpandWidth=false},table.concat(rows))
            local scroll=node('VerticalScrollView',sp..'_scroll',{vertical=true,horizontal=false,preferredHeight=290,minHeight=290,flexibleHeight=0,
                verticalScrollbarVisibility='AutoHide',scrollSensitivity=24,scrollbarBackgroundColor='#E1CFAC',scrollbarColors='#C7AD7F|#B99A63|#A98953|#DACFB8'},content)
            sides[#sides+1]=node('Panel',sp,{flexibleWidth=1,minWidth=290,preferredHeight=322,flexibleHeight=0,color='#00000000'},
                node('VerticalLayout',nil,{spacing=4,childForceExpandHeight=false},header..scroll))
        end
        local kinds='';for _,kind in ipairs({'closed','open_sell','open_buy'}) do kinds=kinds..control(p..'edit_'..kind,kindLabel(kind),96) end
        return node('Panel',p..'editor',{active=false,minHeight=0,preferredHeight=418,flexibleHeight=0,color='#00000000'},node('VerticalLayout',nil,{spacing=4,childForceExpandHeight=false},
            label(p..'edit_title','',nil,{fontStyle='Bold'})..horizontal(p..'edit_kinds',kinds)..horizontal(nil,table.concat(sides),322,{spacing=10,childForceExpandWidth=true})..
            horizontal(nil,control(p..'edit_submit','Post',96)..control(p..'edit_available','Available',96,{active=false,tooltip='Deliver available'}))))
    end
    local iconShapes={
        wood={{'Text',0,4,20,20,'▲'},{'Text',0,0,24,20,'▲'},{'Panel',0,-7,4,6}},
        brick={{'Panel',-5,5,9,6},{'Panel',5,5,9,6},{'Panel',0,-3,18,6}},
        sheep={{'Panel',-5,-6,2,7,nil,0,'#493829'},{'Panel',3,-6,2,7,nil,0,'#493829'},
            {'Text',-4,2,18,22,'●',0,'#FFF9EB',19},{'Text',2,3,18,22,'●',0,'#FFF9EB',19},
            {'Panel',8,1,5,8,nil,12,'#493829'},{'Panel',7,6,5,2,nil,-20,'#493829'}},
        wheat={{'Panel',0,-1,2,21},{'Panel',-4,6,7,3,nil,-35},{'Panel',4,6,7,3,nil,35},{'Panel',-4,1,7,3,nil,-35},{'Panel',4,1,7,3,nil,35},{'Panel',-4,-4,7,3,nil,-35},{'Panel',4,-4,7,3,nil,35}},
        ore={{'Panel',-5,0,10,10,nil,35},{'Panel',4,3,11,11,nil,45},{'Panel',3,-5,8,8,nil,20}},
    }
    local function iconXml(id,item,extra)
        local pieces={}
        for _,shape in ipairs(iconShapes[item]) do
            pieces[#pieces+1]=node(shape[1],nil,{rectAlignment='MiddleCenter',offsetXY=shape[2]..' '..shape[3],width=shape[4],height=shape[5],
                color=shape[8] or palette[item],fontSize=shape[9] or 22,outline=shape[8]=='#FFF9EB' and '#7B6850' or nil,outlineSize='0.5 -0.5',verticalOverflow='Overflow',horizontalOverflow='Overflow',alignment='MiddleCenter',rotation='0 0 '..(shape[7] or 0),raycastTarget=false},shape[6] or '')
        end
        local attrs={width=24,height=24,minWidth=24,preferredWidth=24,minHeight=24,preferredHeight=24,flexibleWidth=0,flexibleHeight=0,
            color='#00000000',tooltip=title(item),raycastTarget=false}
        for k,v in pairs(extra or {}) do attrs[k]=v end
        return node('Panel',id,attrs,table.concat(pieces))
    end
    local function basketXml(id,width)
        local tokens={}
        for _,item in ipairs(items) do
            tokens[#tokens+1]=node('HorizontalLayout',id..'_'..item,{active=false,minWidth=46,preferredWidth=46,flexibleWidth=0,minHeight=26,preferredHeight=26,spacing=0,childForceExpandWidth=false,raycastTarget=false},
                label(id..'_'..item..'_quantity','',22,{fontSize=11,resizeTextForBestFit=true,resizeTextMinSize=8,resizeTextMaxSize=11,raycastTarget=false})..iconXml(nil,item))
        end
        tokens[#tokens+1]=label(id..'_empty','—',24,{color=palette.muted,raycastTarget=false})
        return horizontal(id,table.concat(tokens),26,{minWidth=width,preferredWidth=width,flexibleWidth=0,spacing=0,raycastTarget=false})
    end
    local function advancedXml(p,public)
        local cp=p..'chart_';local plot={}
        plot[#plot+1]=node('Panel',cp..'reference',{rectAlignment='LowerLeft',offsetXY='0 0',width=348,height=1,color='#AD9570',raycastTarget=false})
        for i=1,40 do plot[#plot+1]=node('Panel',cp..'line_'..i,{active=false,rectAlignment='MiddleCenter',width=0,height=1,color=palette.wood,raycastTarget=false}) end
        for i=1,40 do
            local symbols={}
            for n=1,5 do symbols[#symbols+1]=iconXml(cp..'point_'..i..'_icon_'..items[n],items[n],{active=false,rectAlignment='MiddleCenter'}) end
            symbols[#symbols+1]=label(cp..'point_'..i..'_estimate','≈',10,{active=false,rectAlignment='UpperRight',width=10,height=10,fontSize=10,raycastTarget=false})
            symbols[#symbols+1]=label(cp..'point_'..i..'_future','F',9,{active=false,rectAlignment='LowerRight',width=9,height=10,fontSize=9,color=palette.muted,raycastTarget=false})
            plot[#plot+1]=node('Button',cp..'point_'..i,{active=false,rectAlignment='LowerLeft',offsetXY='0 0',width=28,height=28,
                minHeight=28,preferredHeight=28,colors='#00000000|#FFFFFF22|#FFFFFF33|#00000000',tooltip='Implied price'},table.concat(symbols))
        end
        local legend={}
        for n=1,5 do local item=items[n];legend[#legend+1]=iconXml(nil,item)..label(nil,title(item),49,{fontSize=11,raycastTarget=false}) end
        local chart=label(cp..'heading','Implied gold per card',nil,{rectAlignment='UpperLeft',width=416,height=26,offsetXY='0 0',tooltip='Barter estimates start at 0.25 gold per card. The mean is weighted by the number of cards.'})..
            node('Panel',cp..'plot',{rectAlignment='LowerLeft',offsetXY='50 48',width=348,height=260,color='#E9DABD'},table.concat(plot))..
            label(cp..'max','',48,{rectAlignment='LowerLeft',offsetXY='0 290',height=20,preferredHeight=20,fontSize=11})..
            label(cp..'min','',48,{rectAlignment='LowerLeft',offsetXY='0 40',height=20,preferredHeight=20,fontSize=11})..
            label(cp..'first','',90,{rectAlignment='LowerLeft',offsetXY='50 22',height=20,preferredHeight=20,fontSize=11})..
            label(cp..'last','',90,{rectAlignment='LowerLeft',offsetXY='308 22',height=20,preferredHeight=20,fontSize=11,alignment='MiddleRight'})..
            label(cp..'message','',300,{rectAlignment='MiddleCenter',height=26,alignment='MiddleCenter',color=palette.muted})..
            label(cp..'axis','Roll',150,{rectAlignment='LowerLeft',offsetXY='145 0',height=20,preferredHeight=20,fontSize=11,color=palette.muted,tooltip='Completed dice rolls'})
        local groups={}
        for _,section in ipairs({'sells','buys','closed'}) do
            local bp=p..'book_'..section..'_';local closed=section=='closed'
            local rows={label(bp..'label','',nil,{fontStyle='Bold',minHeight=22,preferredHeight=22})}
            for i=1,4 do
                local id=bp..'row_'..i
                local cells=label(id..'_owner','',closed and 170 or 112,{fontSize=12,raycastTarget=false})..
                    basketXml(id..'_give',closed and 310 or 110)
                if closed then cells=cells..label(nil,'→',28,{color=palette.muted,raycastTarget=false})..basketXml(id..'_receive',310)
                else cells=cells..label(id..'_when','',200,{fontSize=11,color=palette.muted,raycastTarget=false}) end
                rows[#rows+1]=node('Button',id,{active=false,minWidth=0,preferredWidth=closed and 904 or 450,flexibleWidth=1,minHeight=29,preferredHeight=29,flexibleHeight=0,
                    colors='#EEE2C9|#E1CFAC|#D4BA89|#DACFB8'},horizontal(nil,cells,26,{spacing=2,padding='6 6 0 0',raycastTarget=false}))
            end
            rows[#rows+1]=horizontal(nil,control(bp..'prev','‹',24,{minHeight=20,preferredHeight=20})..label(bp..'page','',70,{alignment='MiddleCenter',minHeight=20,preferredHeight=20,fontSize=11})..control(bp..'next','›',24,{minHeight=20,preferredHeight=20}),20)
            groups[#groups+1]=node('VerticalLayout',p..'book_'..section,{minHeight=170,preferredHeight=170,flexibleHeight=0,spacing=2,childForceExpandHeight=false},table.concat(rows))
        end
        local main=horizontal(nil,node('Panel',p..'chart',{minWidth=426,preferredWidth=426,flexibleWidth=0,minHeight=340,preferredHeight=340,color='#00000000'},chart)..
            node('VerticalLayout',p..'book',{flexibleWidth=1,spacing=0,childForceExpandHeight=false},groups[1]..groups[2]),340,{spacing=8})
        local controls=horizontal(nil,dropdown(p..'market_resource',5,140,true)..control(p..'market_spot','Spot',64)..control(p..'market_future','Future',64)..control(p..'market_history','History',76)..
            label(nil,'≈ Estimated   F Future',170,{fontSize=12,color=palette.muted}))
        if public then controls=horizontal(nil,label(nil,'Market · All resources',nil,{fontStyle='Bold',fontSize=20})..label(nil,'≈ Estimated   F Future',170,{fontSize=12,color=palette.muted})) end
        local key=horizontal(p..'resource_key',table.concat(legend),24,{spacing=0})
        return node('Panel',p..'advanced',{active=false,preferredHeight=580,flexibleHeight=0,color='#00000000'},node('VerticalLayout',nil,{spacing=4,childForceExpandHeight=false},controls..main..key..groups[3]))
    end
    local tabs={{'market','Market'},{'activity','My activity'},{'ledger','Ledger'},{'compose','New trade'}}
    mount=function()
        local all={baseUI or ''}
        for _,seat in ipairs(seats) do
            local p='capcat_'..seat..'_';local content={};local nav={}
            content[#content+1]=horizontal(nil,label(nil,'Exchange',nil,{fontSize=18,fontStyle='Bold',tooltip='Drag to move'})..control(p..'close','×',26,{onClick='capcatClick'}),28,{spacing=6})
            for _,tab in ipairs(tabs) do nav[#nav+1]=control(p..'tab_'..tab[1],tab[2],100,{onClick='capcatClick'}) end
            content[#content+1]=horizontal(p..'tabs',table.concat(nav))
            content[#content+1]=label(p..'status','',nil,{active=false,minHeight=22,preferredHeight=22,color='#9B4936'})
            local rows={}
            for r=1,rowCount do
                local cells={}
                for c=1,cellCount do
                    local id=p..'r'..r..'c'..c
                    cells[#cells+1]=label(id..'Text','',nil,{active=false,minWidth=0,minHeight=0,horizontalOverflow='Wrap'})
                    cells[#cells+1]=control(id..'Button','',96,{active=false,minWidth=0,minHeight=0})
                end
                rows[#rows+1]=node('Panel',p..'row_'..r,{active=false,flexibleHeight=0,color='#00000000'},horizontal(nil,table.concat(cells),26,{padding='6 6 0 0',spacing=6}))
            end
            local normal=node('VerticalLayout',p..'normal_content',{rectAlignment='UpperLeft',offsetXY='0 0',height=4,padding='0 0 2 2',spacing=4,
                childAlignment='UpperLeft',childForceExpandHeight=false},table.concat(rows))
            content[#content+1]=node('VerticalScrollView',p..'normal',{vertical=true,horizontal=false,preferredHeight=0,minHeight=0,flexibleHeight=1,
                verticalScrollbarVisibility='AutoHide',scrollbarBackgroundColor='#E1CFAC',scrollbarColors='#C7AD7F|#B99A63|#A98953|#DACFB8',scrollSensitivity=24},normal)
            content[#content+1]=editorXml(p);content[#content+1]=advancedXml(p)
            local inner=node('Panel',nil,{color=palette.paper,padding='14 14 12 12'},node('VerticalLayout',nil,{spacing=4,childForceExpandHeight=false},table.concat(content)))
            local windowXml=node('Panel',p..'window',{active=false,allowDragging=true,returnToOriginalPositionWhenReleased=false,restrictDraggingToParentBounds=true,
                rectAlignment='MiddleCenter',width=640,height=560,color='#00000000',padding='1 1 1 1'},inner)
            local launcher=control(p..'toggle','Exchange',118,{onClick='capcatClick',allowDragging=true,returnToOriginalPositionWhenReleased=false,restrictDraggingToParentBounds=true,
                rectAlignment='UpperRight',offsetXY='-80 -170',width=118,height=32,fontSize=16,tooltip='Click to open · Drag to move'})
            all[#all+1]=node('Panel',nil,{visibility=seat},launcher..windowXml)
        end
        env.UI.setXml(table.concat(all));uiMounted=true
    end
    render=function()
        if not uiMounted then mount() end
        if env.UI.loading then env.Wait.frames(render,1);return end
        local old=handlers;handlers={};actions={}
        if #old>0 then env.Wait.time(function() for _,name in ipairs(old) do if not actions[name] then env[name]=nil end end end,10) end
        local inventory=R.snapshot()
        local screen=env.getObjectFromGUID('ca7ca7')
        if screen and screen.UI then
            if screen~=screenObject then
                screenObject=screen;screenAttributes={}
                screen.UI.setXml(node('Panel','capcat_public_screen',{active=true,width=940,height=636,position='0 0 -110',rotation='0 0 180',scale='2.6 2.6 1',color=palette.paper,padding='14 14 12 12'},
                    advancedXml('capcat_public_',true)))
            end
            screenActions={}
            if screen.UI.loading then
                env.Wait.frames(function() if screenObject==screen then render() end end,1)
            else
                renderMarket(nil,Exchange.view(state,nil,{}),screen)
                screen.UI.setAttribute('capcat_public_advanced','active','true')
            end
        else screenObject=nil;screenAttributes={};screenActions={} end
        for _,seat in ipairs(seats) do
            local p='capcat_'..seat..'_';local w=window(seat);set(p..'window','active',w.open)
            local projection=Exchange.view(state,seat,inventory)
            local unread,deliverable=notifications(seat,projection)
            set(p..'tab_activity','text',unread>0 and 'My activity ●' or 'My activity')
            set(p..'tab_activity','tooltip',unread>0 and unread..' activity updates' or 'Your offers and bids')
            set(p..'tab_ledger','text',deliverable>0 and 'Ledger · '..deliverable or 'Ledger')
            set(p..'tab_ledger','tooltip',deliverable>0 and deliverable..' futures available for delivery' or 'Outstanding futures and completed trades')
            if w.open then
                local advanced=w.tab=='market';local compose=w.tab=='compose'
                set(p..'window','width',advanced and 940 or 640);set(p..'window','height',advanced and (w.market and w.market.resource~='all' and 520 or 700) or 560)
                for _,tab in ipairs(tabs) do chooseButton(p..'tab_'..tab[1],w.tab==tab[1] or tab[1]=='ledger' and w.tab=='history' and w.returnTab=='ledger' or tab[1]=='activity' and w.tab=='history' and w.returnTab=='activity' or tab[1]=='market' and (w.tab=='detail' or w.tab=='resource_history' or w.tab=='history' and w.returnTab~='ledger' and w.returnTab~='activity')) end
                local errors={insufficient_inventory='Not enough resources in hand.',stale_revision='Trade changed. Reopen it.',invalid_bundle='Add items to at least one side.',invalid_state='Recovery required.',nothing_available='Nothing available yet.'}
                local status=not ready and 'Loading…' or (busy and 'Finishing trade…' or (errors[w.message] or w.message))
                if blocked then status=blocked=='refresh_failed' and 'Refresh failed. Data retained.' or 'Recovery required.' end
                set(p..'status','active',status~='');set(p..'status','text',status);set(p..'status','color',w.messageOk and not busy and not blocked and '#3D7047' or '#9B4936')
                set(p..'normal','active',not compose and not advanced)
                set(p..'editor','active',compose);set(p..'advanced','active',advanced)
                local rows=body(seat,projection)
                if w.tab=='activity' then
                    unread=0;for _ in pairs(w.activityUpdates) do unread=unread+1 end
                    set(p..'tab_activity','text',unread>0 and 'My activity ●' or 'My activity')
                    set(p..'tab_activity','tooltip',unread>0 and unread..' activity updates' or 'Your offers and bids')
                end
                if pending and blocked then for _,entry in ipairs(pending.cards) do if entry.from==seat or entry.to==seat then
                    table.insert(rows,1,{cells={button('Retry recovery',function() R.recover(seat) end,128,true)},height=30});break
                end end end
                assert(#rows<=rowCount,'exchange layout exceeds row capacity')
                local height=0
                for r=1,rowCount do
                    local spec=rows[r];set(p..'row_'..r,'active',spec~=nil)
                    if spec then
                        height=height+spec.height+4
                        set(p..'row_'..r,'minHeight',spec.height);set(p..'row_'..r,'preferredHeight',spec.height)
                        set(p..'row_'..r,'color',spec.color or '#00000000')
                        for c=1,cellCount do
                            local cell=spec.cells[c]
                            for _,tag in ipairs({'Text','Button'}) do
                                local id=p..'r'..r..'c'..c..tag;local active=cell~=nil and cell.tag==tag;set(id,'active',active)
                                if active then
                                    set(id,'text',cell.value)
                                    set(id,'preferredWidth',cell.width or 80);set(id,'flexibleWidth',cell.width and 0 or 1)
                                    if tag=='Text' then
                                        set(id,'color',cell.color);set(id,'fontSize',cell.fontSize or 14);set(id,'preferredHeight',spec.height);set(id,'tooltip',cell.tooltip or cell.value)
                                    else chooseButton(id,cell.selected);set(id,'tooltip',cell.tooltip or cell.value);bind(id,seat,cell.fn)
                                    end
                                end
                            end
                        end
                    end
                end
                set(p..'normal_content','height',math.max(4,height+4))
                local scrollKey=w.tab..'/'..w.page..'/'..height
                if w.normalView~=scrollKey then env.UI.setAttribute(p..'normal','verticalNormalizedPosition','1');w.normalView=scrollKey end
                if compose then renderEditor(seat) elseif advanced then renderMarket(seat,projection) end
            end
        end
    end
    function R.screenClick(player,value,id)
        if not player or type(player.color)~='string' then return end
        local fn=screenActions[id]
        if fn then fn() end
    end
    function R.click(player,value,id)
        local seat=player and player.color;if not seatSet[seat] then return end
        local p='capcat_'..seat..'_';local w=window(seat)
        if id==p..'toggle' then w.open=not w.open;render();return end
        if id==p..'close' then w.open=false;render();return end
        for _,tab in ipairs(tabs) do if id==p..'tab_'..tab[1] then
            w.tab=tab[1];w.page=1;if w.tab=='compose' then w.form=nil elseif w.tab=='ledger' then w.completed=false end;render();return
        end end
        local action=actions[id]
        if action and action.seat==seat and action.fn then action.fn(value) end
    end
    return R
end
