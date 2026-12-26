@echo off
rem Issue 426: the production B core, three seeds, native staging-table cells. Nothing is deleted.
setlocal
cd /d "%~dp0..\..\.."
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
rem Optional arguments are a fresh scratch folder and a packed atlas destination.
set "OUT=%TEMP%\voidsworn-rebake-%RANDOM%-%RANDOM%"
if not "%~1"=="" set "OUT=%~f1"
mkdir "%OUT%" || exit /b 1
set "DEST=%OUT%\atlases"
if not "%~2"=="" set "DEST=%~f2"
echo Packing to "%DEST%"
"%VT%\blender\blender-4.5.14-windows-x64\blender.exe" -b -t 8 --python-exit-code 1 -P tools/blender/vfx/bake_route_b.py -- "%OUT%" --resolution 128 --tile 768 --seeds 3
if not "%ERRORLEVEL%"=="0" exit /b 1
if not exist "%OUT%\bake.json" exit /b 1
rem Run the Python preflight below with the same interpreter as the packer.
set "PY=%USERPROFILE%\Downloads\ComfyUI_windows_portable\python_embeded\python.exe"
"%PY%" -B -c "import pathlib,sys; exec(pathlib.Path(sys.argv[1]).read_text().split('# ROUTE_PREFLIGHT\n',1)[1])" "%~f0" "%OUT%"
if not "%ERRORLEVEL%"=="0" exit /b 1
"%PY%" tools/blender/vfx/pack_routes.py "%OUT%" "%DEST%" --route b --production
exit /b %ERRORLEVEL%

# ROUTE_PREFLIGHT
import json
from PIL import Image

root = pathlib.Path(sys.argv[2])
bake = json.loads((root / 'bake.json').read_text())
records = bake['records']
expected = {(kind, seed) for kind in ('impact', 'flash') for seed in range(3)}
if (bake['route'] != 'b' or len(records) != len(expected)
        or {(r['kind'], r['seed']) for r in records} != expected
        or any(r['route'] != 'b' or type(r['seed']) is not int or r['frames'] != 16 for r in records)):
    sys.exit('Expected six complete route B records')

# pack_routes discovers seed directories independently of bake.json.
for kind in ('impact', 'flash'):
    folders = {p.name for p in (root / kind).glob('s*') if p.is_dir()}
    if folders != {'s0', 's1', 's2'}:
        sys.exit('Unexpected seed folders for ' + kind)
    for folder in sorted(folders):
        for index in range(16):
            path = root / kind / folder / f'smoke_{index:02d}.png'
            with Image.open(path) as frame:
                if frame.size != (768, 768):
                    sys.exit('Unexpected smoke frame size: ' + str(path))
                frame.load()
