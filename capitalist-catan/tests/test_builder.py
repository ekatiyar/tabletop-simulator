import copy
import importlib.util
import json
import os
import shutil
import subprocess
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('build_save', ROOT / 'build_save.py')
builder = importlib.util.module_from_spec(spec)
spec.loader.exec_module(builder)


LUA = os.environ.get('LUA52') or shutil.which('lua5.2') or str(Path(os.environ.get('TMPDIR', '/tmp')) / 'capcat-lua52/usr/bin/lua5.2')


class BuilderTests(unittest.TestCase):
    def setUp(self):
        self.source = {'SaveName': 'original', 'LuaScript': 'function onLoad(s) end\nfunction onSave() return "{}" end\nfunction onMapLoad(p) end\nfunction onUpdate() end',
                       'LuaScriptState': '{"legacy":42}', 'XmlUI': '<!-- original -->',
                       'ObjectStates': [{'GUID': '42fd8e', 'LuaScript': 'original object'}, {'GUID': '5a86cb'}]}

    def test_injection_preserves_source_objects_state_and_ui(self):
        before = copy.deepcopy(self.source)
        built = builder.augment(self.source, ROOT)
        self.assertEqual(self.source, before)
        self.assertEqual(built['ObjectStates'], before['ObjectStates'])
        self.assertEqual(built['LuaScriptState'], before['LuaScriptState'])
        self.assertEqual(built['XmlUI'], before['XmlUI'])
        self.assertTrue(built['LuaScript'].startswith(before['LuaScript']))
        self.assertEqual(built['LuaScript'].count(builder.MARKER), 1)
        self.assertEqual(built['SaveName'], 'Catan - Exchange & Ledger')
        self.assertEqual(json.loads(json.dumps(built)), built)

    def test_public_market_screen_is_added_by_fishermen_bag_once_and_preserved_on_update(self):
        source = copy.deepcopy(self.source)
        source['ObjectStates'].append({'GUID': '10d984', 'Name': 'Bag', 'Nickname': 'Fish - Fishermen of Catan',
                                      'Transform': {'posX': -51.2, 'posY': 0.65, 'posZ': 2.6}})
        before = copy.deepcopy(source)
        built = builder.augment(source, ROOT)
        self.assertEqual(source, before)
        self.assertEqual(built['ObjectStates'][:-1], before['ObjectStates'])
        screen = built['ObjectStates'][-1]
        self.assertEqual(screen['GUID'], 'ca7ca7')
        self.assertEqual(screen['Name'], 'BlockSquare')
        self.assertTrue(screen['Locked'])
        self.assertFalse(screen['Hands'])
        self.assertEqual(screen['Transform']['rotY'], 90)
        for axis in 'XYZ':
            self.assertEqual(screen['Transform']['scale' + axis], 1)
        self.assertLess(screen['Transform']['posX'], -51.2)
        screen['Transform']['posZ'] = 5
        updated = builder.augment(built, ROOT, update=True)
        self.assertEqual(updated['ObjectStates'], built['ObjectStates'])
        self.assertEqual(updated['LuaScriptState'], built['LuaScriptState'])
        self.assertEqual(len([o for o in updated['ObjectStates'] if o['GUID'] == 'ca7ca7']), 1)

    def test_public_screen_guid_collision_does_not_replace_an_existing_object(self):
        source = copy.deepcopy(self.source)
        source['ObjectStates'].append({'GUID': 'ca7ca7', 'Name': 'Card', 'Nickname': 'Existing card'})
        with self.assertRaisesRegex(ValueError, 'GUID'):
            builder.augment(source, ROOT)

    def test_reject_duplicate_or_incompatible_source(self):
        built = builder.augment(self.source, ROOT)
        with self.assertRaises(ValueError):
            builder.augment(built, ROOT)
        self.source['LuaScript'] = 'function onLoad(s) end'
        with self.assertRaises(ValueError):
            builder.augment(self.source, ROOT)

    def test_write_copies_thumbnail_and_refuses_overwrite(self):
        with tempfile.TemporaryDirectory(prefix='capcat-builder-') as tmp:
            source = Path(tmp) / 'source.json'
            source.write_text(json.dumps(self.source))
            source.with_suffix('.png').write_bytes(b'thumbnail')
            output = Path(tmp) / 'save.json'
            builder.build(source, output, ROOT)
            self.assertEqual(source.read_text(), json.dumps(self.source))
            self.assertEqual(output.with_suffix('.png').read_bytes(), b'thumbnail')
            with self.assertRaises(FileExistsError):
                builder.build(source, output, ROOT)
            builder.build(source, output, ROOT, overwrite=True)

    def test_refuse_source_overwrite_even_with_overwrite_option(self):
        with tempfile.TemporaryDirectory(prefix='capcat-builder-') as tmp:
            source = Path(tmp) / 'source.json'
            source.write_text(json.dumps(self.source))
            source.with_suffix('.png').write_bytes(b'thumbnail')
            with self.assertRaises(ValueError):
                builder.build(source, source, ROOT, overwrite=True)

    def test_missing_thumbnail_never_creates_output(self):
        with tempfile.TemporaryDirectory(prefix='capcat-builder-') as tmp:
            source, output = Path(tmp) / 'source.json', Path(tmp) / 'save.json'
            source.write_text(json.dumps(self.source))
            with self.assertRaises(FileNotFoundError):
                builder.build(source, output, ROOT)
            self.assertFalse(output.exists())

    @unittest.skipUnless(Path(LUA).is_file(), 'Lua 5.2 required')
    def test_composed_handlers_keep_legacy_behavior_and_original_ui(self):
        source = copy.deepcopy(self.source)
        source['XmlUI'] = '\n<!-- Original ]] UI ]=] -->'
        source['LuaScript'] = """
log = {}
function onLoad(s) log[#log+1] = 'legacyLoad:'..s end
function onSave() return 'legacySave' end
function onMapLoad(p) log[#log+1] = 'legacyMap:'..p.name end
function onUpdate() return 'dice_unchanged' end
function onObjectDrop(c,o) log[#log+1] = 'legacyDrop:'..c..o end
function onPlayerAction(p,a,targets)
    log[#log+1]='legacyAction:'..a
    return a~='legacy-denied'
end
"""
        with tempfile.TemporaryDirectory(prefix='capcat-composition-') as tmp:
            root = Path(tmp)
            (root / 'exchange.lua').write_text("return {kind='engine'}")
            (root / 'market.lua').write_text("return {kind='market'}")
            (root / 'runtime.lua').write_text("""
return function(engine, market, env, originalUI)
    assert(engine.kind=='engine')
    assert(market.kind=='market')
    assert(env==_G)
    capturedUI = originalUI
    return {
        load=function(s) log[#log+1]='exchangeLoad:'..s end,
        save=function(s) return s..':exchangeSave' end,
        reset=function() log[#log+1]='exchangeReset' end,
        changed=function() log[#log+1]='exchangeChanged' end,
        click=function() end, input=function() end,
        screenClick=function(player,value,id) log[#log+1]='screen:'..player.color..':'..id end,
        allowAction=function(targets) return targets[1]~='journal-card' end
    }
end
""")
            built = builder.augment(source, root)
        script = built['LuaScript'] + """
onLoad('saved')
assert(log[1]=='legacyLoad:saved' and log[2]=='exchangeLoad:saved')
assert(onSave()=='legacySave:exchangeSave')
onMapLoad({name='fresh'})
assert(log[3]=='exchangeReset' and log[4]=='legacyMap:fresh')
onObjectDrop('Red','card')
assert(log[5]=='legacyDrop:Redcard' and log[6]=='exchangeChanged')
assert(onUpdate()=='dice_unchanged')
assert(onPlayerAction({},'pick-up',{'journal-card'})==false)
assert(#log==6)
assert(onPlayerAction({},'pick-up',{'unrelated'})==true)
assert(log[7]=='legacyAction:pick-up')
assert(onPlayerAction({},'legacy-denied',{'unrelated'})==false)
assert(log[8]=='legacyAction:legacy-denied')
capcatScreenClick({color='Grey'},nil,'capcat_public_book_closed_next')
assert(log[9]=='screen:Grey:capcat_public_book_closed_next')
""" + '\nassert(capturedUI==' + builder.lua_string(source['XmlUI']) + ')'
        result = subprocess.run([LUA, '-'], input=script, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(builder.DEFAULT_SOURCE.is_file() and Path(LUA).is_file(), 'Local workshop template and Lua 5.2 required')
    def test_real_template_preservation_and_composed_syntax(self):
        raw = builder.DEFAULT_SOURCE.read_bytes()
        source = json.loads(raw)
        built = builder.augment(source, ROOT)
        for key, value in source.items():
            if key not in {'LuaScript', 'SaveName', 'ObjectStates'}:
                self.assertEqual(built[key], value, key)
        self.assertEqual(built['ObjectStates'][:len(source['ObjectStates'])], source['ObjectStates'])
        self.assertEqual(builder.DEFAULT_SOURCE.read_bytes(), raw)
        # MoonSharp accepts this pre-existing operator; stock Lua needs ~= for parsing.
        script = built['LuaScript'].replace('!=', '~=')
        result = subprocess.run([LUA, '-'], input='assert(load(' + builder.lua_string(script) + '))', text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(Path(LUA).is_file(), 'Lua 5.2 required')
    def test_native_dice_receiver_counts_completed_rolls_once_and_preserves_other_receivers(self):
        source = copy.deepcopy(self.source)
        source['LuaScript'] = """
rolls, legacyRolls, legacyDeals = 0, 0, 0
m_DiceEventReceiver = {{call=function(name,p)
    if name=='onDiceRolled' then legacyRolls=legacyRolls+1 end
    if name=='onCardsDealt' then legacyDeals=legacyDeals+1 end
end}}
function registerDiceEventReceiver(p) table.insert(m_DiceEventReceiver,p.Obj) end
function removeDiceEventReceiver(p)
    for i,v in ipairs(m_DiceEventReceiver) do
        if v==p.Obj then table.remove(m_DiceEventReceiver,i);return end
    end
end
function onLoad(s) end
function onSave() return '{}' end
function onMapLoad(p) end
function onUpdate()
    for _,receiver in ipairs(m_DiceEventReceiver) do receiver.call('onDiceRolled',{iResult=8}) end
    return 'original-update'
end
function onCardsDealt(p)
    for _,receiver in ipairs(m_DiceEventReceiver) do receiver.call('onCardsDealt',p) end
end
"""
        with tempfile.TemporaryDirectory(prefix='capcat-dice-') as tmp:
            root = Path(tmp)
            (root / 'exchange.lua').write_text('return {}')
            (root / 'market.lua').write_text('return {}')
            (root / 'runtime.lua').write_text("""
return function()
    return {load=function() end, reset=function() end,
        diceRolled=function(p) assert(p.iResult==8);rolls=rolls+1 end}
end
""")
            built = builder.augment(source, root)
        script = built['LuaScript'] + """
onLoad('');assert(#m_DiceEventReceiver==2)
assert(onUpdate()=='original-update');assert(rolls==1 and legacyRolls==1)
onCardsDealt({iResult=8});assert(rolls==1 and legacyDeals==1)
onLoad('');assert(#m_DiceEventReceiver==2)
onUpdate();assert(rolls==2 and legacyRolls==2)
onMapLoad({});onUpdate();assert(rolls==3 and legacyRolls==3)
"""
        result = subprocess.run([LUA, '-'], input=script, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_update_preserves_current_game_objects_and_exact_saved_ledger(self):
        current = builder.augment(self.source, ROOT)
        current['SaveName'] = 'Game in progress'
        current['LuaScriptState'] = '{"legacy":42,"capcat_exchange":{"schemaVersion":1,"state":{"schemaVersion":1,"contracts":{"7":{"test":"debt"}}}}}'
        current['ObjectStates'].append({'GUID': 'abcdef', 'Transform': {'posX': 13}, 'LuaScriptState': 'hand state'})
        current['XmlUI'] = '<Panel>old runtime UI</Panel>'
        before = copy.deepcopy(current)
        updated = builder.augment(current, ROOT, update=True, title='Current game - Updated')
        self.assertEqual(current, before)
        self.assertEqual(updated['ObjectStates'], current['ObjectStates'])
        self.assertEqual(updated['LuaScriptState'], current['LuaScriptState'])
        self.assertEqual(updated['XmlUI'], self.source['XmlUI'])
        self.assertEqual(updated['LuaScript'].count(builder.MARKER), 1)
        self.assertEqual(updated['SaveName'], 'Current game - Updated')

    def test_update_accepts_legacy_wrapper_and_preserves_original_ui_and_state(self):
        current = copy.deepcopy(self.source)
        current['LuaScript'] += ('\n\n' + builder.MARKER + '\ndo\n'
                                 '    local engine = {}\n'
                                 '    local makeRuntime = function() end\n'
                                 '    local runtime = makeRuntime(engine, _G, '
                                 + builder.lua_string(self.source['XmlUI']) + ')\nend\n')
        current['XmlUI'] = '<Panel>runtime UI</Panel>'
        current['LuaScriptState'] = '{"capcat_exchange":{"schemaVersion":1,"state":{"schemaVersion":1,"contracts":{}}}}'
        before = copy.deepcopy(current)
        updated = builder.augment(current, ROOT, update=True)
        self.assertEqual(current, before)
        self.assertEqual(updated['ObjectStates'], before['ObjectStates'])
        self.assertEqual(updated['LuaScriptState'], before['LuaScriptState'])
        self.assertEqual(updated['XmlUI'], self.source['XmlUI'])
        self.assertEqual(updated['LuaScript'].count(builder.MARKER), 1)
        self.assertTrue('makeRuntime(engine, market, _G, ' in updated['LuaScript'])

    def test_update_accepts_market_wrapper_without_duplicate_injection(self):
        current = builder.augment(self.source, ROOT)
        self.assertTrue('makeRuntime(engine, market, _G, ' in current['LuaScript'])
        current['LuaScriptState'] = '{"capcat_exchange":{"schemaVersion":2,"state":{"schemaVersion":2,"contracts":{}}}}'
        updated = builder.augment(current, ROOT, update=True)
        self.assertEqual(updated['LuaScriptState'], current['LuaScriptState'])
        self.assertEqual(updated['ObjectStates'], current['ObjectStates'])
        self.assertEqual(updated['XmlUI'], self.source['XmlUI'])
        self.assertEqual(updated['LuaScript'].count(builder.MARKER), 1)
        self.assertEqual(updated['LuaScript'].count('local market = (function()'), 1)

    def test_missing_exchange_state_requires_explicit_empty_repair(self):
        current = builder.augment(self.source, ROOT)
        current['LuaScriptState'] = '{"legacy":42,"capcat_exchange":{"schemaVersion":1}}'
        with self.assertRaises(ValueError):
            builder.augment(current, ROOT, update=True)
        updated = builder.augment(current, ROOT, update=True, repair_empty_exchange=True)
        self.assertEqual(json.loads(updated['LuaScriptState']), {'legacy': 42})
        self.assertEqual(updated['ObjectStates'], current['ObjectStates'])

    def test_empty_repair_cannot_erase_an_existing_ledger_or_pending_transfer(self):
        current = builder.augment(self.source, ROOT)
        for payload in ({'schemaVersion': 1, 'state': {'schemaVersion': 1}},
                        {'schemaVersion': 1, 'pending': {'cards': ['a']}}):
            current['LuaScriptState'] = json.dumps({'capcat_exchange': payload})
            with self.assertRaises(ValueError):
                builder.augment(current, ROOT, update=True, repair_empty_exchange=True)

    def test_update_requires_a_previously_injected_source(self):
        with self.assertRaises(ValueError):
            builder.augment(self.source, ROOT, update=True)


if __name__ == '__main__':
    unittest.main()
