extends "res://world/stop_sky_shots.gd"
# Issue 2662 run 16: the normal-launch proof. The checks list takes only */test/ scripts, so this wrapper runs
# stop_sky_shots.gd in its r512_player mode (the real Battle.start_scenario path, no preview flags).


func _init() -> void:
	mode = "r512_player"
	super._init()
