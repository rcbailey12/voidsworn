import sys, runpy, os
a = sys.argv[1:]
blend = None; script = None; rest = []
i = 0
while i < len(a):
    x = a[i]
    if x == '--': rest = a[i+1:]; break
    if x in ('-b', '--factory-startup', '--background'): pass
    elif x == '--python-exit-code': i += 1
    elif x == '-P': i += 1; script = a[i]
    elif x.endswith('.blend'): blend = x
    i += 1
import bpy
if blend: bpy.ops.wm.open_mainfile(filepath=blend)
sys.argv = [script, '--'] + rest
sys.path.insert(0, os.path.dirname(os.path.abspath(script)))
runpy.run_path(script, run_name='__main__')
