"""Publish the checked full bake to the layered runtime paths."""
import argparse
import json
from pathlib import Path
import shutil
import tempfile

from pack_pilots import PILOTS, ROOT, digest, pack_death, verify_atlases, verify_piece


DEST = ROOT / 'godot/fx/atlases/layer_pilots'
URI = 'res://fx/atlases/layer_pilots/'


def verified_source(source, file):
    path = source / file['name']
    if path.stat().st_size != file['bytes'] or digest(path) != file['sha256']:
        raise ValueError(f'Pack receipt does not match {path}')
    return path


def publish(source, promote_review_bake=False):
    pack = json.loads((source / 'bake_manifest.json').read_text(encoding='utf-8'))
    mode = 'cpu-smoke' if promote_review_bake else 'optix-full'
    if pack['mode'] != mode or pack['revision'] != 'r2' or pack['atlases'].keys() != PILOTS.keys():
        raise ValueError(f'Expected a complete r2 {mode} pack')
    manifest = DEST / 'registry.json'
    if promote_review_bake and manifest.exists() and json.loads(manifest.read_text())['mode'] != mode:
        raise ValueError('The reviewed bake cannot overwrite the full bake')
    records = pack['source']['records']
    registry = dict(revision=pack['revision'], mode=mode, events={})
    # No game path is touched until every layer and piece passes its receipt and format check.
    with tempfile.TemporaryDirectory(prefix='voidsworn-pilot-publish-') as temp:
        staged = Path(temp)
        for name, (_, expected) in PILOTS.items():
            spec = pack['atlases'][name]
            record = records[name]
            pixels = 1024 if promote_review_bake else record['pixels']
            if spec['layers'].keys() != expected or len(spec['pieces']) != {
                'sunward_death': 12, 'glasswright_death': 24, 'sunward_heavy_hit': 0,
            }[name]:
                raise ValueError(f'Unexpected layers or fracture pieces for {name}')
            event = dict(faction=record['faction'], hull=record['hull'], origin_uv=record['origin_uv'],
                         seconds=record['seconds'], card_width=pack['source']['camera']['width'],
                         card_length=pack['source']['camera']['normalized_ship_to_card'], maps={}, pieces=[])
            if name.endswith('_death'):
                event['death_style'] = {'voidsworn': 'drumbeat', 'ithar': 'shatter'}[record['faction']]
            for layer, maps in spec['layers'].items():
                kind = f'lw_{layer}_{name}'
                folder = staged / kind
                folder.mkdir()
                paths = {}
                for ch in ('color', 'flow', 'thickness'):
                    dest = folder / f'{kind}_{ch}.png'
                    shutil.copyfile(verified_source(source, maps['files'][ch]), dest)
                    pack_death.write_import(dest, URI + kind + '/' + dest.name)
                    paths[ch] = dest
                verify_atlases(paths, pixels, layer)
                event['maps'][layer] = dict(kind=kind, pixels=pixels)
            for piece in spec['pieces']:
                file = verified_source(source, piece['asset'])
                if verify_piece(file) != piece['triangles']:
                    raise ValueError(f'Fracture triangle count changed on {file}')
                kind = f'lw_debris_{name}'
                folder = staged / kind
                folder.mkdir(exist_ok=True)
                dest = folder / f'{kind}_{file.name}'
                shutil.copyfile(file, dest)
                event['pieces'].append(dict(path=kind + '/' + dest.name,
                                            **{key: piece[key] for key in ('pivot_card', 'velocity_card', 'spin_rad',
                                                                           'release_seconds')}))
            if event['pieces']:
                # Keep the motion from fracture_pilots.py's preview with the meshes that use it.
                event.update(drag=1.8, travel=1.46 if name == 'sunward_death' else 1.0)
            registry['events'][name] = event
        DEST.mkdir(parents=True, exist_ok=True)
        for folder in staged.iterdir():
            shutil.copytree(folder, DEST / folder.name, dirs_exist_ok=True)
        manifest.write_text(json.dumps(registry, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('pack', type=Path)
    parser.add_argument('--promote-review-bake', action='store_true',
                        help='Initial promotion of the merged r2 proof only, never a full-bake replacement')
    args = parser.parse_args()
    publish(args.pack, args.promote_review_bake)
