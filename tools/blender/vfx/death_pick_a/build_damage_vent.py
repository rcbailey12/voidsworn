"""Issue 4580 DEATH-SMOKE-LAYER-AUDIT: `damage_vent` 4K volumetric rising plume builder.

Permanently replaces the 48 px-cropped `vent_color.png` that fx_damage_plume.gd + fx_gas_batch.gd
have been sampling via the wormy `sin(s * 8.0 - flow)` wobble (forensic audit dec25). Builds a
neutral light-grey-to-white volumetric rising smoke/vapour plume rendered at 1024x1024 per cell in
a 4x4 grid (16-frame loop), packed Phase 2 into:
- fx/atlases/death_vfx/damage_vent/damage_vent_color.png      (4096^2, 16 x 1024px cells)
- fx/atlases/death_vfx/damage_vent/damage_vent_flow.png       (2048^2, 16 x  512px cells)
- fx/atlases/death_vfx/damage_vent/damage_vent_thickness.png  (2048^2, 16 x  512px cells)

Godot's fx_shaders.gd DAMAGE_PLUME samples UV.y = mix(0.95, 0.05, s) so the plume root maps to
image Y = 0.95 (bottom of cell) and the plume crown to Y = 0.05 (top). `colour_sheath` tints the
neutral grey per faction so one authored plume carries Sunward dark soot, Hullbreaker oily smoke,
Glasswright pale iridescent vapour and so on without separate bakes.

NOT in ASSET_ORDER (that tuple is frozen at 7 Stage-1 death cores). ASSETS["damage_vent"] carries
the standalone bake contract; bake_all.py dispatches on --assets damage_vent only.
"""
from __future__ import annotations

import pathlib
import time

import bpy

import common
from specs import ASSETS

ASSET_KEY = "damage_vent"
SEED = 358100

# Per-frame plume evolution (16 frames in a 4x4 grid):
# frame 0: brief wisp just opening | frame 2-4: rising rich column | frame 7-9: peak billow +
# crown | frame 12-15: dispersing fade. Phase_W advects 4D noise so the loop reads smoothly.
PHASE_W_CURVE = tuple(i * (1.0 / 16.0) for i in range(16))
# Issue 4580 Neon R1: raised early frames so root_gas reads as natural rising vapour plumes
# instead of a stubby cliff. Previous (0.58, 0.86, 1.08, ...) gave root_gas f00..f02 a flat
# horizontal top edge that oscillated across the split_stream mix line.
HEIGHT_CURVE = (
    0.72, 0.96, 1.18, 1.30,
    1.42, 1.52, 1.60, 1.66,
    1.68, 1.68, 1.66, 1.62,
    1.56, 1.46, 1.32, 1.12,
)
DENSITY_CURVE = (
    8.5, 11.5, 14.0, 15.5,
    16.0, 15.5, 14.2, 12.8,
    11.4, 9.8, 8.2, 6.6,
    5.2, 3.9, 2.8, 1.8,
)
HOT_CORE_CURVE = (
    0.65, 1.80, 2.60, 2.95,
    2.80, 2.40, 1.95, 1.50,
    1.10, 0.75, 0.48, 0.28,
    0.15, 0.07, 0.03, 0.0,
)


def _make_volume_domain():
    """Cube enclosing the plume, sized to match the 2.2-unit ortho frame.

    Plume base sits at Y = -1.00 (near the frame bottom so UV.y = 0.95 in Godot's shader samples
    the hot root). Crown reaches Y ~ +1.00 at HEIGHT_CURVE peak 2.00 (near the frame top, UV.y ~
    0.05 at s = 1 crown). Cube goes slightly beyond the frame vertically so the Cycles above/below
    fades in build_aaa_damage_vent_volume have a dispersion band without clipping into the frame.
    """
    me = bpy.data.meshes.new("damage_vent_domain")
    me.from_pydata(
        [
            (-1.10, -1.10, -1.10), ( 1.10, -1.10, -1.10),
            ( 1.10,  1.15, -1.10), (-1.10,  1.15, -1.10),
            (-1.10, -1.10,  1.10), ( 1.10, -1.10,  1.10),
            ( 1.10,  1.15,  1.10), (-1.10,  1.15,  1.10),
        ],
        [],
        [
            (0, 1, 2, 3), (4, 5, 6, 7),
            (0, 1, 5, 4), (2, 3, 7, 6),
            (0, 3, 7, 4), (1, 2, 6, 5),
        ],
    )
    me.update()
    ob = bpy.data.objects.new("damage_vent_domain", me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def _build_lights(sc):
    key = common.add_area_light(sc, "vent_key", (-2.6, 2.0, 4.8), energy=820.0, size=2.8, color=(1.0, 0.96, 0.92))
    rim = common.add_area_light(sc, "vent_rim", (2.8, -2.0, 2.0), energy=680.0, size=2.6, color=(0.86, 0.94, 1.0))
    fill = common.add_area_light(sc, "vent_fill", (0.0, -2.8, 2.4), energy=320.0, size=3.6, color=(0.78, 0.84, 0.98))
    hot = common.add_point_light(sc, "vent_hot_root", (0.0, -0.80, 0.35), energy=180.0, radius=0.18, color=(1.0, 0.70, 0.30))
    for lo in (key, rim, fill, hot):
        lo.visible_camera = False
    return [key, rim, fill, hot], hot


def build_scene_for_inspection():
    """Build the damage_vent scene (domain, material, lights) without rendering."""
    spec = ASSETS[ASSET_KEY]
    sc = common.reset_scene(frame_end=spec["sim_frames"])
    cam = common.setup_ortho_camera(sc, ortho_scale=2.2, z=6.0)
    common.setup_world(sc, color=(0.020, 0.024, 0.032), strength=0.08)
    dom = _make_volume_domain()
    mat, w_node, height_node, den_node, hot_den_node = common.build_aaa_damage_vent_volume(
        dom,
        "damage_vent_mat",
        outer_color=(0.86, 0.87, 0.90),
        mid_color=(0.46, 0.46, 0.48),
        deep_color=(0.16, 0.16, 0.17),
        hot_core_color=(0.98, 0.72, 0.32),
        anisotropy=0.44,
        density_base=DENSITY_CURVE[0],
        hot_density_base=HOT_CORE_CURVE[0],
        base_y=-0.88,
        plume_height=HEIGHT_CURVE[0],
        column_radius=0.45,
    )
    lights, hot = _build_lights(sc)
    return dict(
        scene=sc,
        camera=cam,
        domain=dom,
        material=mat,
        phase_node=w_node,
        height_node=height_node,
        density_node=den_node,
        hot_density_node=hot_den_node,
        lights=lights,
        hot_root=hot,
    )


def run(
    out_dir: pathlib.Path,
    *,
    phase: str = "all",
    tile: int = 1024,
    samples: int = 128,
    resolution: int = 0,
    cpu: bool = False,
    frame_indices: list[int] | None = None,
) -> dict:
    """Render the 16 damage_vent frames to `lit_{i:02d}.png` at `tile` x `tile` resolution.

    Phase 2 pack_and_sheets composes these 16 into:
      color: 4x4 grid at tile*4 (default 4096x4096)
      flow/thickness: Phase 2 downsamples to tile*2 (default 2048x2048) via per-band resize.
    `resolution` is accepted for signature parity but unused (no Mantaflow).
    """
    _ = resolution
    spec = ASSETS[ASSET_KEY]
    folder = out_dir / ASSET_KEY
    folder.mkdir(parents=True, exist_ok=True)

    t0 = time.monotonic()
    ctx = build_scene_for_inspection()
    sc = ctx["scene"]

    if phase == "sim":
        return dict(
            asset=ASSET_KEY,
            phase="sim",
            resolution=0,
            noise_scale=0,
            sim_seconds=0.0,
        )

    backend, devices = common.setup_cycles(
        sc,
        tile,
        cpu=cpu,
        samples=samples,
        denoise=spec["use_denoising"],
        max_bounces=8,
        volume_bounces=2,
        volume_step_rate=0.25,
        seed=SEED,
    )
    sc.render.resolution_x = int(tile)
    sc.render.resolution_y = int(tile)
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"
    sc.render.film_transparent = True

    w_node = ctx["phase_node"]
    height_node = ctx["height_node"]
    density_node = ctx["density_node"]
    hot_den_node = ctx["hot_density_node"]
    hot_root = ctx["hot_root"]

    sample_frames = spec["sample_frames"]
    indices = frame_indices if frame_indices is not None else list(range(len(sample_frames)))
    rt0 = time.monotonic()
    for i in indices:
        fr = sample_frames[i]
        sc.frame_set(fr)
        w_node.outputs[0].default_value = PHASE_W_CURVE[i]
        height_node.outputs[0].default_value = HEIGHT_CURVE[i]
        density_node.outputs[0].default_value = DENSITY_CURVE[i]
        hot_den_node.outputs[0].default_value = HOT_CORE_CURVE[i]
        hot_root.data.energy = 60.0 + 180.0 * (HOT_CORE_CURVE[i] / 3.0)
        sc.render.filepath = str(folder / f"lit_{i:02d}.png")
        bpy.ops.render.render(write_still=True)
    render_seconds = time.monotonic() - rt0

    mode = "cpu-selftest" if cpu else f"{backend.lower()}-full"
    print(f"BAKE_DONE {ASSET_KEY} mode={mode} backend={backend} tile={tile} render={render_seconds:.1f}s", flush=True)
    return dict(
        asset=ASSET_KEY,
        mode=mode,
        status="selftest_cpu" if cpu else "baked_gpu",
        backend=backend,
        device=devices,
        resolution=0,
        noise_scale=0,
        tile=tile,
        samples=samples,
        frames=len(indices),
        sim_seconds=0.0,
        render_seconds=round(render_seconds, 2),
        total_seconds=round(time.monotonic() - t0, 2),
        channels=list(spec["channels"]),
    )
