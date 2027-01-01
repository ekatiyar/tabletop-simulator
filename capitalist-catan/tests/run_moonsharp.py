"""Run the Lua suites against the interpreter shipped with Windows TTS."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
ASSEMBLY = Path('/mnt/e/SteamLibrary/steamapps/common/Tabletop Simulator/Tabletop Simulator_Data/Managed/MoonSharp.Interpreter.dll')
DOTNET = '/mnt/c/Program Files/dotnet/dotnet.exe'
CSC = '/mnt/c/Windows/Microsoft.NET/Framework64/v4.0.30319/csc.exe'


def windows(path):
    return subprocess.check_output(['wslpath', '-w', str(path)], text=True).strip()


def literal(value):
    equals = '='
    while ']' + equals + ']' in value:
        equals += '='
    return '[' + equals + '[\n' + value + ']' + equals + ']'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--assembly', type=Path, default=ASSEMBLY)
    parser.add_argument('suites', nargs='*', default=['tests/exchange_test.lua', 'tests/exchange_regression_test.lua', 'tests/runtime_test.lua', 'tests/delivery_runtime_test.lua', 'tests/component_test.lua', 'tests/component_runtime_test.lua', 'tests/contract_model_test.lua', 'tests/contract_runtime_test.lua', 'tests/market_test.lua', 'tests/ui_test.lua', 'tests/ui_polish_test.lua', 'tests/ui_revision_test.lua', 'tests/public_screen_test.lua'])
    args = parser.parse_args()
    sources = ['exchange.lua', 'runtime.lua', 'market.lua', 'tests/fake_tts.lua'] + args.suites
    prefix = '''outputs={}
function print(...)
 local a={};for i=1,select('#',...) do a[i]=tostring(select(i,...)) end
 outputs[#outputs+1]=table.concat(a,' | ')
end
os.exit=function(code) if code~=0 then error('suite failed',0) end end
'''
    prefix += 'sources={' + ','.join('[' + json.dumps(name) + ']=' + literal((ROOT / name).read_text()) for name in sources) + '}\n'
    prefix += 'function dofile(path) return assert(load(sources[path],path))() end\n'
    with tempfile.TemporaryDirectory(prefix='capcat-moonsharp-', dir=os.environ.get('TMPDIR', '/tmp')) as tmp:
        tmp = Path(tmp)
        runner = tmp / 'runner.exe'
        subprocess.run([CSC, '/nologo', '/target:exe', '/out:' + windows(runner), windows(ROOT / 'tests/MoonSharpRunner.cs')], check=True)
        runner.with_suffix('.runtimeconfig.json').write_text(json.dumps({'runtimeOptions': {'tfm': 'net8.0', 'framework': {'name': 'Microsoft.NETCore.App', 'version': '8.0.0'}}}))
        status = 0
        for suite in args.suites:
            script = tmp / (Path(suite).stem + '.lua')
            script.write_text(prefix + '\ndofile(' + json.dumps(suite) + ')')
            print('TTS MoonSharp: ' + suite, flush=True)
            result = subprocess.run([DOTNET, 'exec', windows(runner), windows(args.assembly), windows(script)])
            status = status or result.returncode
        return status


if __name__ == '__main__':
    raise SystemExit(main())
