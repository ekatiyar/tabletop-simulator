local function eq(a,b) assert(a==b,'expected '..tostring(b)..', got '..tostring(a)) end
local function clone(x)
    if type(x)~='table' then return x end
    local y={};for k,v in pairs(x) do y[k]=clone(v) end;return y
end
return function(Exchange, Runtime)
    local f={objects={}, hands={}, handTransforms={}, timers={}, time=0, tokens={}, nextToken=1, failDeal={}, messages={},dealOptions={},dealAttempts={},sourceInvalidations={}}
    local names={wood='Lumber',brick='Bricks',sheep='Wool',wheat='Grain',ore='Ore'}
    local env={Player={}, JSON={}, Wait={}, UI={}}
    f.env=env
    env.JSON.encode=function(t) local k='json'..f.nextToken;f.nextToken=f.nextToken+1;f.tokens[k]=clone(t);return k end
    env.JSON.decode=function(s) if s=='' or s=='{}' or not s then return {} end;return clone(assert(f.tokens[s],'bad JSON')) end
    env.Wait.time=function(fn,delay,repeats)
        local timer={fn=fn,at=f.time+delay,delay=delay,repeats=repeats or 1};f.timers[#f.timers+1]=timer;return timer
    end
    env.Wait.frames=function(fn,n) return env.Wait.time(fn,(n or 1)/60) end
    env.Wait.stop=function(t) t.stopped=true end
    function f:advance(seconds)
        local finish=self.time+seconds
        for _=1,10000 do
            local nextTimer = nil
            for _,t in ipairs(self.timers) do if not t.stopped and t.at<=finish and (not nextTimer or t.at<nextTimer.at) then nextTimer=t end end
            if not nextTimer then self.time=finish;return end
            self.time=nextTimer.at
            if nextTimer.repeats==-1 then nextTimer.at=nextTimer.at+nextTimer.delay
            elseif nextTimer.repeats>1 then nextTimer.repeats=nextTimer.repeats-1;nextTimer.at=nextTimer.at+nextTimer.delay
            else nextTimer.stopped=true end
            nextTimer.fn()
        end
        error('timer loop')
    end
    for _,seat in ipairs({'Orange','Red','White','Purple','Blue','Green'}) do
        f.hands[seat]={}
        f.handTransforms[seat]={position={x=0,y=1,z=20},scale={x=8,y=4,z=4},
            right={x=1,y=0,z=0},up={x=0,y=1,z=0},forward={x=0,y=0,z=1}}
        env.Player[seat]={color=seat,seated=true,getHandObjects=function() return f.hands[seat] end,
            getHandCount=function() return 1 end,getHandTransform=function() return clone(f.handTransforms[seat]) end}
    end
    for index,seat in ipairs({'Orange','Red','White','Purple','Blue','Green'}) do f.handTransforms[seat].position.x=index*10 end
    env.getObjectFromGUID=function(guid) return f.objects[guid] end
    env.getAllObjects=function() local a={};for _,o in pairs(f.objects) do a[#a+1]=o end;return a end
    env.broadcastToColor=function(message,seat) f.messages[#f.messages+1]={message=message,seat=seat} end
    env.UI.getXml=function() return '<!-- legacy UI -->' end
    local nodes,parts,xmlCache={}, {}, ''
    local function escape(value)
        return tostring(value):gsub('&','&amp;'):gsub('<','&lt;'):gsub('>','&gt;'):gsub('"','&quot;')
    end
    local function unescape(value)
        return value:gsub('&quot;','"'):gsub('&lt;','<'):gsub('&gt;','>'):gsub('&amp;','&')
    end
    setmetatable(f,{__index=function(_,key)
        if key~='xml' then return nil end
        if not xmlCache then
            local rendered={}
            for i,part in ipairs(parts) do
                if type(part)=='string' then rendered[i]=part else
                    if part.dirty then
                        local attrs={part.tag}
                        for _,name in ipairs(part.order) do attrs[#attrs+1]=' '..name..'="'..escape(part.attrs[name])..'"' end
                        attrs[#attrs+1]=part.close;part.open=table.concat(attrs);part.dirty=false
                    end
                    rendered[i]=part.open
                end
            end
            xmlCache=table.concat(rendered)
        end
        return xmlCache
    end})
    env.UI.setXml=function(xml)
        nodes,parts={},{};local cursor=1;local stack={}
        for first,opening,last in xml:gmatch('()(<[^!][^>]*>)()') do
            if opening:match('^</') then table.remove(stack) else
                local id=opening:match(' id="([^"]*)"')
                local node={attrs={},order={},open=opening,tag=opening:match('^<[%w]+'),close=opening:match('/>$') and '/>' or '>',parent=stack[#stack]}
                for key,value in opening:gmatch(' ([%w_]+)="([^"]*)"') do
                    node.attrs[key]=unescape(value);node.order[#node.order+1]=key
                end
                if id then
                    parts[#parts+1]=xml:sub(cursor,first-1)
                    nodes[id]=node;parts[#parts+1]=node;cursor=last
                end
                if not opening:match('/>$') then stack[#stack+1]=node end
            end
        end
        parts[#parts+1]=xml:sub(cursor);xmlCache=xml
    end
    env.UI.setAttribute=function(id,key,value)
        local node=assert(nodes[id],'unknown UI id: '..id)
        if node.attrs[key]==nil then node.order[#node.order+1]=key end
        node.attrs[key]=tostring(value);node.dirty=true;xmlCache=nil
    end
    function f:attribute(id,key) return assert(nodes[id],'unknown UI id: '..id).attrs[key] end
    function f:active(id)
        local node=assert(nodes[id],'unknown UI id: '..id)
        while node do
            if node.attrs.active=='false' or node.attrs.interactable=='false' then return false end
            node=node.parent
        end
        return true
    end
    function f:invoke(r,seat,id,value)
        local event=value~=nil and 'onValueChanged' or 'onClick'
        local callback=assert(self:attribute(id,event),'missing '..event..': '..id)
        local name=assert(callback:match('^([%w_]+)'),'invalid callback: '..callback)
        local fn=env[name];assert(fn,'unknown callback: '..name)
        fn({color=seat},value,id)
    end
    function f:add(r,seat,side,item,quantity,timing)
        local prefix='capcat_'..seat..'_edit_'..side
        self:invoke(r,seat,prefix..'_add')
        local slot=nil
        for i=1,12 do
            local id=prefix..'_slot_'..i
            if nodes[id] and self:attribute(id,'active')~='false' then slot=id end
        end
        assert(slot,'no visible component slot')
        local indices={wood=0,brick=1,sheep=2,wheat=3,ore=4}
        self:invoke(r,seat,slot..'_resource',tostring(assert(indices[item],'unknown item')))
        local count=tonumber(self:attribute(slot..'_count','text'))
        local delta=quantity-assert(count,'component count missing')
        for _=1,math.abs(delta) do self:invoke(r,seat,slot..(delta>0 and '_plus' or '_minus')) end
        local when=self:attribute(slot..'_when','text')
        if (timing=='future' and when~='Future') or (timing=='immediate' and when~='Now') then self:invoke(r,seat,slot..'_when') end
        return slot
    end
    local function unhand(object)
        for _,hand in pairs(f.hands) do for i=#hand,1,-1 do if hand[i]==object then table.remove(hand,i) end end end
    end
    local function invalidateSourceRegistration(object)
        if not f.invalidateHandOnLock then return end
        local registered=false
        for _,hand in pairs(f.hands) do for _,card in ipairs(hand) do if card==object then registered=true end end end
        if not registered then return end
        env.Wait.time(function()
            if not object.locked or object.interactable then return end
            unhand(object);f.sourceInvalidations[#f.sourceInvalidations+1]=object.getGUID()
        end,1/60)
    end
    function f:card(guid,item,seat)
        local o={guid=guid,tag='Card',interactable=true,use_hands=true,position={x=0,y=1,z=0},locked=false,item=item}
        local motion,epoch=nil,0
        local function updatePosition()
            if not motion then return end
            local fraction=math.min(1,(f.time-motion.started)/motion.duration)
            for _,axis in ipairs({'x','y','z'}) do o.position[axis]=motion.origin[axis]+(motion.target[axis]-motion.origin[axis])*fraction end
        end
        o.destruct=function() unhand(o);f.objects[guid]=nil end
        o.isDestroyed=function() return f.objects[guid]~=o end
        o.getGUID=function() return guid end;o.getName=function() return names[item] or item end
        o.getLock=function() return o.locked end;o.setLock=function(v)
            -- Model interrupted motion conservatively; native registration behavior is checked separately.
            if f.nativeDeal and v then updatePosition();epoch=epoch+1;motion=nil end
            o.locked=v
            if v then invalidateSourceRegistration(o) end
        end
        o.getPosition=function() updatePosition();return clone(o.position) end
        o.setPosition=function(p) epoch=epoch+1;motion=nil;unhand(o);o.position={x=p.x or p[1],y=p.y or p[2],z=p.z or p[3]} end
        o.getRotation=function() return {0,180,0} end;o.setRotation=function() end
        o.deal=function(_,color)
            f.dealAttempts[#f.dealAttempts+1]={guid=guid,color=color,time=f.time,interactable=o.interactable,locked=o.locked}
            if f.failDeal[guid] then return end
            if f.nativeDeal then
                local options=f.dealOptions[guid] or {};local duration=options.settle or 0.6
                epoch=epoch+1;local this=epoch;unhand(o)
                motion={origin=clone(o.position),target=clone(f.handTransforms[color].position),started=f.time,duration=duration}
                local function register()
                    if epoch~=this or o.isDestroyed() or not o.interactable or o.locked then return end
                    unhand(o);f.hands[color][#f.hands[color]+1]=o
                end
                env.Wait.time(register,options.register or 0.4)
                if options.transientUntil then env.Wait.time(function() if epoch==this then unhand(o) end end,options.transientUntil) end
                env.Wait.time(function()
                    if epoch~=this or o.isDestroyed() then return end
                    updatePosition();motion=nil;register()
                end,duration)
                return
            end
            env.Wait.time(function()
                if o.isDestroyed() then return end
                unhand(o);o.position=clone(f.handTransforms[color].position);f.hands[color][#f.hands[color]+1]=o
            end,0.1)
        end
        self.objects[guid]=o;if seat then o.position=clone(self.handTransforms[seat].position);self.hands[seat][#self.hands[seat]+1]=o end
        return o
    end
    function f:deck(guid,cards,seat)
        local o={guid=guid,tag='Deck',locked=false,interactable=true,position={x=0,y=1,z=0},cards={}}
        for _,c in ipairs(cards) do
            self.objects[c.guid]=nil;unhand(c);o.cards[#o.cards+1]=c
        end
        o.destruct=function() unhand(o);f.objects[guid]=nil end
        o.isDestroyed=function() return f.objects[guid]~=o end
        o.getGUID=function() return guid end;o.getName=function() return 'Mixed deck' end
        o.getLock=function() return o.locked end;o.setLock=function(v) o.locked=v;if v then invalidateSourceRegistration(o) end end
        o.getPosition=function() return clone(o.position) end;o.getRotation=function() return {0,180,0} end
        o.getObjects=function() local a={};for i,c in ipairs(o.cards) do a[i]={guid=c.guid,nickname=c.getName(),index=i-1} end;return a end
        o.takeObject=function(p)
            local target = nil
            for i,c in ipairs(o.cards) do if c.guid==p.guid then target=table.remove(o.cards,i);break end end
            assert(target,'unknown guid')
            if #o.cards==1 then
                local last=o.cards[1];last.position=clone(o.position);f.objects[guid]=nil;unhand(o);f.objects[last.guid]=last
                if seat then f.hands[seat][#f.hands[seat]+1]=last end
                o.remainder=last
            end
            env.Wait.time(function()
                f.objects[target.guid]=target
                if p.position then target.setPosition(p.position) end
                if p.callback_function then p.callback_function(target) end
            end,f.extractDelay or 0.05)
            return target
        end
        self.objects[guid]=o;if seat then o.position=clone(self.handTransforms[seat].position);self.hands[seat][#self.hands[seat]+1]=o end
        return o
    end
    function f:runtime(saved)
        local r=Runtime(Exchange,dofile('market.lua'),env,'<!-- legacy UI -->');r.load(saved or '');self:advance(4);return r
    end
    function f:view(r,seat) return Exchange.view(env.JSON.decode(r.save('{}')).capcat_exchange.state,seat or 'Red',r.snapshot()) end
    function f:post(r,give,receive,a,b)
        local giveBasket,receiveBasket={immediate={},future={}},{immediate={},future={}}
        giveBasket[a or 'immediate']=give;receiveBasket[b or 'immediate']=receive
        local result=r.dispatch('Red',{type='post',kind='closed',give=giveBasket,receive=receiveBasket})
        eq(result.ok,true);return result.id
    end
    function f:accept(r,id)
        local l=nil
        for _,listing in ipairs(self:view(r).listings) do if listing.id==id then l=listing;break end end
        assert(l,'listing not found: '..id)
        return r.dispatch('Blue',{type='accept',listing=id,revision=l.revision})
    end
    function f:click(r,seat,label)
        local first=assert(self.xml:find('visibility="'..seat..'"',1,true))
        local last=self.xml:find('<Panel visibility=',first+1,true)
        local part=self.xml:sub(first,last and last-1 or #self.xml)
        for id,attrs,value in part:gmatch('<Button id="([^"]+)"([^>]*)>(.-)</Button>') do
            local labelText=attrs:match('text="([^"]*)"') or value
            if (labelText==label or id=='capcat_'..seat..'_tab_ledger' and label=='Ledger' or id=='capcat_'..seat..'_tab_activity' and label=='My activity' or attrs:match('tooltip="([^"]*)"')==label) and not attrs:find('active="false"',1,true) and not attrs:find('interactable="false"',1,true) and self:active(id) then
                local callback=attrs:match('onClick="([^"]*)"')
                if env[callback] then env[callback]({color=seat},nil,id) else r.click({color=seat},nil,id) end
                return
            end
        end
        error('button not found: '..seat..' / '..label)
    end
    function f:change(r,seat,label,delta)
        for _=1,math.abs(delta) do self:click(r,seat,(delta>0 and 'Increase ' or 'Decrease ')..label) end
    end
    return f
end
