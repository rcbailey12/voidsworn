# The surface check's one rule for what a painted surface is (issue 601, issue 642, issue 2431). surface_check.py renders with
# it, and stack_cover_selftest.py holds every faction's paint stack to it, so the two can never disagree again.
#   stack    the hull and parts atlases (a material the bake marked p3_textured)
#   glow     a stack's own glowing surface: a material the paint stack marked ps_glow (shared paint_stack.run marks every glow
#            material it hands out), or one of the old fixed glow names
#   liner    an inside in the stack's dark liner (ps_inside)
#   room     an inside still in its sheet room colour
#   bare     anything else: a sheet placeholder material the stack never painted
GLOW = ('p3_glow', 'p3_ember', 'p3_light', 'p3_lamp')


def material_class(m, name=''):
    """stack, glow or bare for one outside material (None or missing is bare)"""
    if m is not None and m.get('p3_textured'): return 'stack'
    if (name or (m.name if m is not None else '')).startswith(GLOW) or (m is not None and m.get('ps_glow')): return 'glow'
    return 'bare'


def cls_of(o, materials):
    """the class of one mesh object; materials is bpy.data.materials"""
    names = [s.material.name if s.material else '' for s in o.material_slots] or ['']
    if o.get('role') == 'interior':
        return 'liner' if all(materials.get(n) is not None and materials[n].get('ps_inside') for n in names if n) and any(names) else 'room'
    worst = 'stack'
    for n in names:
        k = material_class(materials.get(n), n)
        if k == 'bare': return 'bare'
        if k == 'glow': worst = 'glow'
    return worst
