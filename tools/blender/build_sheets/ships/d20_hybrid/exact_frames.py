"""Make a separate delivery GLB from a finished stock export.

The stock exporter raycasts boarding, breach and RCS origins onto the current armor.
These two refits retain the installed sockets instead. The original CPU or native
export must already have the correct node tree and weapons. No geometry is read
from the installed ship. All binary chunks stay byte identical to the new sculpt.
"""
from pathlib import Path
import hashlib
import json
import struct

def read(raw):
    tag,version,size,length,kind=struct.unpack_from('<4sIII4s',raw)
    if tag!=b'glTF' or version!=2 or size!=len(raw) or kind!=b'JSON':
        raise ValueError('Expected a complete GLB 2.0 file')
    return json.loads(raw[20:20+length]),raw[20+length:]

def frames(g,code):
    parent={j:n['name'] for n in g['nodes'] for j in n.get('children',[])}
    out={}
    for i,n in enumerate(g['nodes']):
        if n['name']==code:
            if any(k in n for k in ('matrix','rotation','translation','scale')):
                if n.get('translation',[0,0,0])!=[0,0,0] or n.get('rotation',[0,0,0,1])!=[0,0,0,1] or n.get('scale',[1,1,1])!=[1,1,1] or 'matrix' in n:
                    raise ValueError('Transformed ship root')
            continue
        if 'mesh' in n:continue
        if n['name'] in out:raise ValueError('Duplicate '+n['name'])
        out[n['name']]=(parent[i],n)
    return out

def pin(source,live,output,code):
    c=json.loads(Path(__file__).with_name(code+'_contract.json').read_bytes())
    raw=Path(live).read_bytes()
    if hashlib.sha256(raw).hexdigest()!=c['glb_sha256']:
        raise ValueError('Different installed ship')
    expected=frames(read(raw)[0],code)
    g,binary=read(Path(source).read_bytes())
    actual=frames(g,code)
    if set(actual)!=set(expected) or set(actual)!={r['name'] for r in c['nodes']}:
        raise ValueError('Missing or foreign socket')
    keys=('matrix','rotation','scale','translation','extras')
    changes=[]
    for name,(parent,n) in actual.items():
        owner,ref=expected[name]
        if owner!=parent:raise ValueError('Wrong parent '+name)
        for key in ('kind','weapon','slot','socket'):
            if n.get('extras',{}).get(key)!=ref.get('extras',{}).get(key):raise ValueError('Wrong assignment '+name)
        if any(n.get(k)!=ref.get(k) for k in keys):changes.append(name)
        for k in keys:
            if k in ref:n[k]=ref[k]
            else:n.pop(k,None)
    body=json.dumps(g,separators=(',',':'),allow_nan=False).encode('utf8')
    body+=b' '*(-len(body)%4)
    header=struct.pack('<4sIII4s',b'glTF',2,20+len(body)+len(binary),len(body),b'JSON')
    Path(output).write_bytes(header+body+binary)
    g2,b2=read(Path(output).read_bytes())
    delivered=frames(g2,code)
    if b2!=binary or any(delivered[n][1].get(k)!=v[1].get(k) for n,v in expected.items() for k in keys):
        raise ValueError('GLB frame roundtrip')
    return dict(exact_nodes=len(expected),normalized=changes,unchanged_binary=True)
