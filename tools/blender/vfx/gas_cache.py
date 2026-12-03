"""Hand a completed Mantaflow bake to a separate Blender render process."""
import hashlib
import json
from pathlib import Path

import bpy


def fingerprint(settings, sources):
    digests = [hashlib.sha256(Path(source).read_bytes()).hexdigest() for source in sources]
    return dict(settings=json.loads(json.dumps(settings)), blender=bpy.app.version_string, sources=digests)


def inventory(cache, first, last, noise):
    result = {}
    channels = [('config', 'config'), ('data', 'fluid_data')]
    if noise:
        channels.append(('noise', 'fluid_noise'))
    for channel, stem in channels:
        for frame in range(first, last + 1):
            files = sorted((cache / channel).glob(f'{stem}_{frame:04d}.*'))
            if len(files) != 1 or not files[0].is_file():
                raise RuntimeError(f'Missing Mantaflow {channel} frame {frame} in {cache}')
            stat = files[0].stat()
            if not stat.st_size:
                raise RuntimeError(f'Empty Mantaflow frame: {files[0]}')
            result[files[0].relative_to(cache).as_posix()] = [stat.st_size, stat.st_mtime_ns]
    return result


def begin(cache):
    # Refuse old or partial caches, so no frame can accidentally come from an earlier sim.
    cache.mkdir(parents=True, exist_ok=False)


def save(folder, cache, dom, settings, inputs, seconds):
    if not settings.has_cache_baked_data or (settings.use_noise and not settings.has_cache_baked_noise):
        raise RuntimeError(f'Mantaflow did not finish baking {cache}')
    frames = [settings.cache_frame_start, settings.cache_frame_end, settings.use_noise]
    files = inventory(cache, *frames)
    scene = folder / 'mantaflow.blend'
    if bpy.ops.wm.save_as_mainfile(filepath=str(scene), copy=True, relative_remap=False) != {'FINISHED'}:
        raise RuntimeError(f'Could not save the baked domain in {scene}')
    stat = scene.stat()
    receipt = dict(inputs=inputs, domain=dom.name, frames=frames, files=files,
                   scene=[stat.st_size, stat.st_mtime_ns], seconds=seconds)
    (folder / 'mantaflow.json').write_text(json.dumps(receipt), encoding='utf-8')
    print(f'MANTAFLOW_CACHE_WRITTEN {cache}', flush=True)


def load(folder, cache, inputs):
    scene = folder / 'mantaflow.blend'
    try:
        receipt = json.loads((folder / 'mantaflow.json').read_text(encoding='utf-8'))
        stat = scene.stat()
        if (receipt['inputs'] != inputs or receipt['scene'] != [stat.st_size, stat.st_mtime_ns]
                or receipt['files'] != inventory(cache, *receipt['frames'])):
            raise ValueError('inputs or cache files changed since the CPU sim')
        with bpy.data.libraries.load(str(scene)) as (available, loaded):
            name = receipt['domain']
            if name not in available.objects:
                raise ValueError(f'baked domain {name} missing from the scene')
            loaded.objects = [name]
        dom = loaded.objects[0]
        bpy.context.scene.collection.objects.link(dom)
        ds = dom.modifiers['Mantaflow'].domain_settings
        if (Path(ds.cache_directory) != cache or not ds.has_cache_baked_data
                or (ds.use_noise and not ds.has_cache_baked_noise)):
            raise ValueError('baked domain does not point at the completed cache')
    except (OSError, ValueError, KeyError, TypeError, RuntimeError) as exc:
        raise RuntimeError(f'Missing or stale Mantaflow cache at {cache}: {exc}. Run the CPU sim into a new folder.') from exc
    print(f'MANTAFLOW_CACHE_READ {cache}', flush=True)
    return dom, receipt['seconds']
