"""Station kit preview materials (neutral orbital port palette + legacy fallback).

The default neutral palette follows Ryan's Dec 11 2026 direction for the battle
station: strictly faction-neutral civilian-industrial orbital port alloys
(brushed steel, satin titanium/slate, dark gunmetal conduit framing, crisp
warm-white and soft amber-neutral observation and docking lights; zero Sunward
gold/brass and zero faction cyan/blue motifs).

Material names retain the T2_<zone> contract expected by check.py (including
T2_blue, T2_battery, and T2_viewport). Production mask/trim bake remains in
production.py / neutral_bake.py.
"""
import bpy

# Legacy preview palette for the original hull materials (neutral=False).
LEGACY_ZONES = {
    'plate': (.30, .33, .35),
    'plate2': (.40, .43, .44),
    'trim': (.085, .14, .19),
    'edge': (.22, .25, .27),
    'liner': (.018, .024, .030),
    'deck': (.10, .12, .13),
    'frame': (.19, .22, .24),
    'rack': (.045, .065, .085),
    'recess': (.009, .015, .019),
    'blue': (.18, .52, 1.0),
    'battery': (.28, .105, .025),
    'frost': (.40, .45, .47),
    'glazing': (.025, .055, .075),
    'viewport': (.16, .39, .55),
}

# Strictly neutral orbital-port metallic palette (zero faction hue, zero gold).
ZONES = {
    'plate': (.145, .150, .155),
    'plate2': (.235, .240, .246),
    'trim': (.072, .076, .080),
    'edge': (.112, .116, .122),
    'liner': (.016, .017, .019),
    'deck': (.068, .071, .075),
    'frame': (.096, .100, .105),
    'rack': (.046, .048, .052),
    'recess': (.013, .014, .016),
    'blue': (.96, .90, .78),        # warm-white neutral port marker (name kept for check.py)
    'battery': (.92, .58, .22),     # soft amber-neutral industrial strip
    'frost': (.34, .35, .36),
    'glazing': (.022, .024, .026),  # dark neutral smoked architectural glass
    'viewport': (.88, .80, .66),    # recessed warm-white command gallery glass
    # Sculptural 3D trim zones (issue 2916): strictly neutral orbital-port alloys.
    'steel_trim': (.58, .60, .62),   # crisp brushed titanium-steel chamfer highlight alloy
    'steel_rib': (.275, .282, .290), # satin titanium structural flange & saddle alloy
    'gunmetal': (.042, .045, .049),  # deep machined gunmetal coaming & conduit trough
    'trim_recess': (.011, .012, .014), # deep shadow well inside louvers/galleries/trenches
    'gallery_lit': (.90, .80, .64),  # recessed warm-white observation gallery panes (calm, non-blown-out)
    'dock_lamp': (.96, .64, .24),    # hooded soft amber-neutral docking approach lamps
}

# Per-zone (metallic, roughness) for crisp neutral architectural material contrast.
NEUTRAL_PBR = {
    'plate': (.60, .50),
    'plate2': (.68, .40),
    'trim': (.72, .38),
    'edge': (.68, .42),
    'liner': (.32, .74),
    'deck': (.55, .56),
    'frame': (.66, .46),
    'rack': (.52, .56),
    'recess': (.28, .76),
    'frost': (.50, .48),
    'glazing': (.18, .12),
    'steel_trim': (.88, .24),
    'steel_rib': (.74, .36),
    'gunmetal': (.78, .35),
    'trim_recess': (.28, .76),
    'blue': (.0, .20),
    'battery': (.0, .26),
    'viewport': (.0, .18),
    'gallery_lit': (.0, .20),
    'dock_lamp': (.0, .22),
}

NEUTRAL_EMIT = {
    'blue': ((.96, .85, .66), .64),
    'battery': ((.96, .60, .22), 1.05),
    'viewport': ((.96, .85, .66), 0.68),
    'gallery_lit': ((.96, .85, .66), 0.72),
    'dock_lamp': ((.98, .66, .24), 1.35),
}


def materials(neutral=True):
    palette = ZONES if neutral else {**ZONES, **LEGACY_ZONES}
    mats = {}
    for zone, rgb in palette.items():
        m = bpy.data.materials.new('T2_' + zone)
        m.use_nodes = True
        m.diffuse_color = (*rgb, 1)
        m['rim_soft'] = True
        nodes = m.node_tree.nodes
        links = m.node_tree.links
        bs = nodes.get('Principled BSDF')
        bs.inputs['Base Color'].default_value = (*rgb, 1)
        if neutral:
            metal, rough = NEUTRAL_PBR.get(zone, (.58, .50))
            bs.inputs['Metallic'].default_value = metal
            bs.inputs['Roughness'].default_value = rough
            if zone in NEUTRAL_EMIT:
                ecol, estr = NEUTRAL_EMIT[zone]
                bs.inputs['Emission Color'].default_value = (*ecol, 1)
                bs.inputs['Emission Strength'].default_value = estr
            elif zone not in ('liner', 'recess', 'trim_recess', 'glazing'):
                ao = nodes.new('ShaderNodeAmbientOcclusion')
                ao.inputs['Distance'].default_value = .75
                ao.inputs['Color'].default_value = (*rgb, 1)
                links.new(ao.outputs['Color'], bs.inputs['Base Color'])
        else:
            bs.inputs['Metallic'].default_value = .45
            bs.inputs['Roughness'].default_value = .72
            if zone in ('blue', 'battery', 'viewport'):
                bs.inputs['Emission Color'].default_value = (*rgb, 1)
                bs.inputs['Emission Strength'].default_value = (
                    1.4 if zone == 'blue' else (.65 if zone == 'viewport' else .45)
                )
                bs.inputs['Metallic'].default_value = .0
            elif zone not in ('liner', 'recess'):
                ao = nodes.new('ShaderNodeAmbientOcclusion')
                ao.inputs['Distance'].default_value = .65
                ao.inputs['Color'].default_value = (*rgb, 1)
                links.new(ao.outputs['Color'], bs.inputs['Base Color'])
        mats[zone] = m
    return mats
