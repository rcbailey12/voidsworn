extends RefCounted
# Issue 1204 (the G-6 exit-crash class): resources held in script-level statics outlive the RenderingServer at quit
# and crash the exit on Windows (PC bot runs ended with an access violation after the summary). Every script whose
# statics can hold a texture, mesh, material, shader or font has a static func clear_static() and is on this one list.
# Both quit paths (main.gd quit_clean, battle.gd _quit) call clear_all() after the scene is freed.
# The standing check contrib/opus/tools/gpu_statics_tests.js fails on a GPU-holding static that is not cleared here.

const SCRIPTS := [
	"res://assets/ships/a4_props.gd",
	"res://render/ship_view.gd",
	"res://render/shader_keep.gd",
	"res://render/board.gd",
	"res://render/look.gd",
	"res://render/shader_cache.gd",
	"res://render/sky_read.gd",
	"res://scenes/battle/fx_stub.gd",
	"res://fx/fx.gd",
	"res://fx/fx_death.gd",   # issue 3038: the session's kept load-cover cuts (their pieces hold the seam tell mesh) and Sunward torn iron maps
	"res://fx/fx_death_beats.gd",   # issue 4234: cached Hullbreaker parting loom texture
	"res://fx/fx_hull.gd",
	"res://fx/fx_idle.gd",   # issue 4175: the window cell meshes and their material copies
	"res://fx/terrain_scorch.gd",
	"res://fx/fx_destruct_proxy.gd",   # issue 3080: the session's destruct stand-ins
	"res://fx/fx_layers.gd",   # issue 2419: layer-split switch (its loaded layer scripts)
	"res://fx/layers/debris.gd",   # issue 2419: the debris layer plate material (loaded only when the layer is on)
	"res://fx/layers/muzzle.gd",   # issue 2436: the muzzle layer's cached fx_weapons script (loaded only when the layer is on)
	"res://fx/layers/pilot.gd",   # issue 2533: the pilot layer's cached fire ramp textures
	"res://fx/layers/book.gd",   # issue 3123: weapon layer atlas loads still out (taken back at quit)
	"res://fx/fx_atlas_stock.gd",   # issue 4106: session-persistent bounded FX atlas stock and pending threaded loads (cleared after book.gd)
	"res://portraits/portraits.gd",
	"res://ui/captain_face.gd",
	"res://world/world.gd",
	"res://world/world_bake.gd",
	"res://world/world_planet.gd",
	"res://world/world_rocks.gd",
	"res://world/world_living.gd",
	"res://world/hull_debris.gd",
	"res://world/blocker_visuals.gd",
	"res://ui/campaign/map3d_props.gd",
	"res://ui/campaign/flagship_podium.gd",
	"res://ui/campaign/shipyard_portrait.gd",   # issue 1542: 1-frame ImageTexture portrait snapshot cache
	"res://ui/campaign/fleet_portrait.gd",      # issue 1542: 1-frame ImageTexture fleet portrait snapshot cache
	"res://ui/battle/brand.gd",
	"res://ui/battle/target_card.gd",   # issue 4209: cached trait icon textures
	"res://ui/battle/icons/keel_icons.gd",
	"res://ui/theme/glass_shell.gd",
	"res://ui/theme/h5_theme.gd",
	"res://ui/theme/orders_kit.gd",
	"res://ui/theme/modal_focus.gd",
	"res://ui/theme/shipyard_theme.gd",
	"res://ui/theme/t3_kit.gd",   # issue 3808: the Tier 3 kit's scaled frame textures
]

static var trace := false

# Clear every loaded owner. Never load a new system just to clear its empty cache while closing.
static func clear_all() -> void:
	for p in SCRIPTS:
		if not ResourceLoader.exists(p):
			push_error("static_caches: listed script missing: " + p)
			continue
		if not ResourceLoader.has_cached(p):
			continue
		var t0 := Time.get_ticks_usec()
		var sc = load(p)
		var t1 := Time.get_ticks_usec()
		if sc != null and sc.has_method("clear_static"):
			sc.clear_static()
		if trace:
			print("[main] quit cache %s: fetch %.1f ms, clear %.1f ms" % [
				p, (t1 - t0) / 1000.0, (Time.get_ticks_usec() - t1) / 1000.0])
	trace = false
