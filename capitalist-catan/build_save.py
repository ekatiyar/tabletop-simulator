"""Build a separate Catan save without modifying the cached workshop item."""
import argparse
import copy
import json
import os
import re
from pathlib import Path
import tempfile

MARKER = '-- CAPCAT EXCHANGE v1'
TITLE = 'Catan - Exchange & Ledger'
TTS_HOME = Path(os.environ.get("TTS_HOME", Path.home() / "Documents/My Games/Tabletop Simulator"))
DEFAULT_SOURCE = TTS_HOME / "Mods/Workshop/2104528839.json"
DEFAULT_OUTPUT = TTS_HOME / "Saves" / (TITLE + ".json")

COMPOSITION = '''
    local legacyLoad, legacySave, legacyMapLoad = onLoad, onSave, onMapLoad
    local legacyAction = onPlayerAction
    local runtime = makeRuntime(engine, market, _G, __ORIGINAL_UI__)
    local diceReceiver = {call = function(name, parameters)
        if name == 'onDiceRolled' then runtime.diceRolled(parameters) end
    end}
    function onLoad(saved)
        if legacyLoad then legacyLoad(saved) end
        runtime.load(saved)
        if registerDiceEventReceiver then
            if removeDiceEventReceiver then removeDiceEventReceiver({Obj = diceReceiver}) end
            registerDiceEventReceiver({Obj = diceReceiver})
        end
    end
    function onSave()
        return runtime.save(legacySave and legacySave() or '{}')
    end
    function onMapLoad(parameters)
        runtime.reset()
        return legacyMapLoad(parameters)
    end
    function capcatClick(player, value, id) runtime.click(player, value, id) end
    function capcatScreenClick(player, value, id) runtime.screenClick(player, value, id) end
    function onPlayerAction(player, action, targets)
        if not runtime.allowAction(targets) then return false end
        if legacyAction then return legacyAction(player, action, targets) end
        return true
    end
    local function composeEvent(name)
        local original = _G[name]
        _G[name] = function(...)
            if original then original(...) end
            runtime.changed()
        end
    end
    for _, name in ipairs({
        'onObjectEnterZone', 'onObjectLeaveZone',
        'onObjectEnterContainer', 'onObjectLeaveContainer',
        'onObjectSpawn', 'onObjectDestroy', 'onObjectDrop'
    }) do composeEvent(name) end
end
'''


def lua_string(value):
    equals = ''
    while ']' + equals + ']' in value:
        equals += '='
    return '[' + equals + '[\n' + value + ']' + equals + ']'


def add_market_screen(document):
    objects = document.get('ObjectStates', [])
    existing = next((obj for obj in objects if obj.get('GUID') == 'ca7ca7'), None)
    if existing:
        if existing.get('GMNotes') != 'CAPCAT_PUBLIC_MARKET':
            raise ValueError('Public market screen GUID conflicts with an existing object.')
        return
    bag = next((obj for obj in objects if obj.get('GUID') == '10d984'
                and obj.get('Nickname') == 'Fish - Fishermen of Catan'), None)
    if not bag:
        return
    objects.append({
        'GUID': 'ca7ca7', 'Name': 'BlockSquare', 'Nickname': 'Public Market',
        'Description': 'Live market · All resources', 'GMNotes': 'CAPCAT_PUBLIC_MARKET',
        'Transform': {'posX': -59, 'posY': 10, 'posZ': 2.6,
                      'rotX': 60, 'rotY': 90, 'rotZ': 0,
                      'scaleX': 1, 'scaleY': 1, 'scaleZ': 1},
        'ColorDiffuse': {'r': 0.12, 'g': 0.10, 'b': 0.08},
        'Locked': True, 'Grid': False, 'Snap': False, 'Hands': False,
        'DragSelectable': False, 'Autoraise': False, 'Sticky': False,
        'Tooltip': False, 'HideWhenFaceDown': False,
        'LuaScript': '', 'LuaScriptState': '', 'XmlUI': '',
    })


def augment(source, root=None, update=False, title=None, repair_empty_exchange=False):
    root = Path(root or Path(__file__).resolve().parent)
    script = source.get('LuaScript', '')
    original_ui = source.get('XmlUI', '')
    if update:
        if script.count(MARKER) != 1:
            raise ValueError('Updating requires a previously generated exchange save.')
        prefix, separator, suffix = script.partition('\n\n' + MARKER)
        ui_match = re.search(r'local runtime = makeRuntime\(engine, (?:market, )?_G, \[(=*)\[\n(.*?)\]\1\]\)', suffix, re.DOTALL)
        if not separator or not ui_match:
            raise ValueError('Unrecognized integration; refusing to replace the current script.')
        script, original_ui = prefix, ui_match.group(2)
    elif MARKER in script or 'capcat_exchange' in script:
        raise ValueError('The source already contains the exchange integration; use --update on a saved game.')
    if repair_empty_exchange and not update:
        raise ValueError('Empty-state repair requires --update.')
    required = ('function onLoad(', 'function onSave(', 'function onMapLoad(', 'function onUpdate(')
    guids = {obj.get('GUID') for obj in source.get('ObjectStates', [])}
    if not all(token in script for token in required) or not {'42fd8e', '5a86cb'} <= guids:
        raise ValueError('Incompatible source: expected Catan handlers and map/discard zones.')
    engine = (root / 'exchange.lua').read_text(encoding='utf-8')
    runtime = (root / 'runtime.lua').read_text(encoding='utf-8')
    market = (root / 'market.lua').read_text(encoding='utf-8')
    injection = ('\n\n' + MARKER + '\ndo\n    local engine = (function()\n' + engine +
                 '\n    end)()\n    local market = (function()\n' + market +
                 '\n    end)()\n    local makeRuntime = (function()\n' + runtime +
                 '\n    end)()\n' + COMPOSITION.replace('__ORIGINAL_UI__', lua_string(original_ui)))
    result = copy.deepcopy(source)
    result['SaveName'] = title or (source.get('SaveName', TITLE) if update else TITLE)
    result['LuaScript'] = script + injection
    add_market_screen(result)
    if update:
        saved = json.loads(source.get('LuaScriptState') or '{}')
        payload = saved.get('capcat_exchange')
        if repair_empty_exchange:
            if not isinstance(payload, dict) or payload.get('state') is not None or payload.get('pending'):
                raise ValueError('Repair only supports missing exchange state with no pending transfer; existing ledgers are never reset.')
            saved.pop('capcat_exchange')
            result['LuaScriptState'] = json.dumps(saved)
        elif payload is not None and (not isinstance(payload, dict) or not isinstance(payload.get('state'), dict)):
            raise ValueError('Saved exchange state is missing. Recover it before updating, or explicitly repair a known-empty exchange.')
        result['XmlUI'] = original_ui
    return result


def build(source, output, root=None, overwrite=False, update=False, title=None, repair_empty_exchange=False):
    source, output = Path(source), Path(output)
    thumbnail, output_thumbnail = source.with_suffix('.png'), output.with_suffix('.png')
    if source.resolve() == output.resolve() or thumbnail.resolve() == output_thumbnail.resolve():
        raise ValueError('The output must be separate from the workshop source.')
    if output.suffix.lower() != '.json':
        raise ValueError('The output filename must end in .json.')
    if not overwrite and (output.exists() or output_thumbnail.exists()):
        raise FileExistsError('Output already exists; select it explicitly with --overwrite.')
    document = augment(json.loads(source.read_text(encoding='utf-8-sig')), root, update, title, repair_empty_exchange)
    image = thumbnail.read_bytes()
    encoded = json.dumps(document, ensure_ascii=False, indent=2).encode('utf-8')
    output.parent.mkdir(parents=True, exist_ok=True)
    # Validate and stage both artifacts before replacing either destination.
    temporary = []
    try:
        for destination, data in ((output, encoded), (output_thumbnail, image)):
            with tempfile.NamedTemporaryFile(prefix='capcat-', dir=os.environ.get('TMPDIR', '/tmp'), delete=False) as handle:
                temporary.append((Path(handle.name), destination))
                handle.write(data)
        for staged, destination in temporary:
            if overwrite:
                destination.write_bytes(staged.read_bytes())
            else:
                with destination.open('xb') as handle:
                    handle.write(staged.read_bytes())
    finally:
        for staged, _ in temporary:
            staged.unlink(missing_ok=True)
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path)
    parser.add_argument('--update', action='store_true', help='Update a copy of a game in progress, preserving its objects and exchange ledger.')
    parser.add_argument('--name', help='Display name for the new save.')
    parser.add_argument('--repair-empty-exchange', action='store_true', help='Repair only a missing, known-empty exchange state. Never use for a lost ledger.')
    parser.add_argument('--output', type=Path)
    parser.add_argument('--overwrite', action='store_true', help='Replace only the explicitly named --output save and thumbnail.')
    args = parser.parse_args()
    if args.overwrite and args.output is None:
        parser.error('--overwrite requires an explicit --output path')
    if args.update and (args.source is None or args.output is None):
        parser.error('--update requires explicit --source and --output paths')
    try:
        result = build(args.source or DEFAULT_SOURCE, args.output or DEFAULT_OUTPUT, overwrite=args.overwrite, update=args.update, title=args.name, repair_empty_exchange=args.repair_empty_exchange)
    except (OSError, ValueError, json.JSONDecodeError) as error:
        parser.exit(1, str(error) + '\n')
    print(result)


if __name__ == '__main__':
    main()
