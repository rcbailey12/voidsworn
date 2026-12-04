# Glasswright weapon concepts, run 6

The three installed Needle domes become rib buds at their existing sockets. The Unfinished is the only installed Glasswright ship with both a main tracking gun and a separate point-defence mount. Run 5 remains the [before reference](GW-hard-points-r5.md).

## Installed hard points

IDs in the second column are the scene's socket IDs. The third column names the scene node or muzzle-node family. Multiple muzzle nodes on one socket are not extra guns.

| Hull | Socket | Scene hard point | Mount and weapon class | Concept |
| --- | --- | --- | --- | --- |
| The Unfinished / Ark `I8_37` | L1 | `hp_w0_pulsar_F_0` | Fixed fore, Prism lance | GW-W1b bow Iris |
| The Unfinished / Ark `I8_37` | L2 | `hp_w1_pulsar_F_0` | Fixed fore, Prism lance | GW-W1b bow Iris |
| The Unfinished / Ark `I8_37` | O1 | `hp_w2_pulsar_T_0` | Main tracking, Prism lance | GW-R1 fluted rib tip |
| The Unfinished / Ark `I8_37` | O2 | `hp_w3_turret_T_0` | Small tracking, Needle beam | GW-R2 rib bud, replaces Needle dome |
| The Unfinished / Ark `I8_37` | O3 | `hp_w4_flak_T_0` | Tracking point defence, Mirror veil | GW-R2 rib bud |
| Aperture / Carrier `I16_11` | L1 | `hp_w0_pulsar_F_0` | Fixed fore, Prism lance | GW-W1b bow Iris |
| Aperture / Carrier `I16_11` | O1 | `hp_w1_turret_T_0` | Small tracking, Needle beam | GW-R2 rib bud, replaces Needle dome |
| Prism / Cruiser `I15_11` | L1 | `hp_w0_pulsar_F_0` | Fixed fore, Prism lance | GW-W1b bow Iris |
| Prism / Cruiser `I15_11` | L2 | `hp_w1_pulsar_F_0` | Fixed fore, Prism lance | GW-W1b bow Iris |
| Prism / Cruiser `I15_11` | O1 | `hp_w2_turret_T_0` | Small tracking, Needle beam | GW-R2 rib bud, replaces Needle dome |
| Lancet / Destroyer `I11_37` | S1 | `hp_w0_shard_F_0` through `_2` | Fixed fore, Prism shards | Keep the fitted shard emitter |
| Lancet / Destroyer `I11_37` | T1 | `hp_w1_startorp_F_0` | Fixed fore, Star torpedo | Keep the fitted launcher |
| Sliver / Frigate `I14_23` | S1 | `hp_w0_shard_F_0` through `_2` | Fixed fore, Prism shards | Keep the fitted shard emitter |
| Starling / fighter export `ithar_GV2` | G1 | `hp_w0_guns_T_0` | Small tracking, fighter guns | GW-R2 rib bud assignment, not drawn on the capital ship sheets |
| Bomber export `ithar_GW4` | BT | `hp_w0_bombs_T_0` and `_1` | Fixed hardware, bomb tube. The squadron weapon has all-arc targeting in the rules | Keep the fitted release tube |

The three replacements are Ark O2, Aperture O1 and Prism O1. Ark O3 was already a rib bud in run 5 and still is. The Aperture's H1/H2 hangar lenses and the Ark's stern drive optics are not guns and stay as they were.

The Sliver lancer (`i_wisp_l`) and Warded Prism (`i_song_w`) have different rules loadouts but no separate installed scene or matching new hard point. The Lancer's fixed lance would be GW-W1b and the Warded Prism's tracking lance would be GW-R1 if fitted later. Neither gets a new socket in this concept. Ringing Aperture (`i_carrier_a`) changes the wing count, not the gun slots.

Sources are [Godot rules](../../../../godot/rules/data/tables.json), [hull mappings](../../../../godot/render/hull_table.gd), the installed scene data in `godot/gen/ships/`, and the matching [build sheets](../../../../docs/ship_pipeline/build_sheets/).

## Tracking and hits

| Design | Tracks | Takes a hit |
| --- | --- | --- |
| GW-W1b bow Iris | Fixed fore. The existing bow skin opens in place and the ship does the aiming. | The bow skin takes the shared wound and leak. On slot loss the optic goes dark, then wrecks with the bow. |
| GW-R1 fluted rib tip | The terminal rib yaws about the socket normal while the root skin bends and stays joined to the hull. | The tip takes the shared wound and leak, jams or goes dark on slot loss, and wrecks with the hull. No runtime cut. |
| GW-R2 rib bud | The blunt emitter yaws about its socket normal and the surrounding rib skin flexes with it. | The bud takes the shared wound and leak, jams or goes dark on slot loss, and wrecks with the hull. No runtime cut. |

## Review sheets

| Hull | Camera 26 | Camera 60 |
| --- | --- | --- |
| The Unfinished / Ark | [I8_37 camera 26](GW-I8_37-camera26-r6.png) | [I8_37 camera 60](GW-I8_37-camera60-r6.png) |
| Aperture / Carrier | [I16_11 camera 26](GW-I16_11-camera26-r6.png) | [I16_11 camera 60](GW-I16_11-camera60-r6.png) |
| Prism / Cruiser | [I15_11 camera 26](GW-I15_11-camera26-r6.png) | [I15_11 camera 60](GW-I15_11-camera60-r6.png) |

[Camera contact sheet](GW-camera-contact-r6.png) | [Ark O1 fluted rib tip](GW-I8_37-GW-R1-O1-close-r6.png) | [Ark O3 rib bud](GW-I8_37-GW-R2-O3-close-r6.png)

Ark O1 and O3 have full 360-degree travel. The new close-ups use the same fixed view across rest, port (+48 degrees) and starboard (-48 degrees) for each socket. These are samples, not arc limits. A ray from each shown muzzle clears the source Ark hull. The close-ups are native 3D concept renders on the Ark hull, not enlarged battle-camera crops. The blue arrows show aim, not fire.

The Prism camera sheets retain the approved run 2914 r4 hull and crossbar shown in run 5. Only the Needle dome at O1 changes in the concept. The blue and violet panels, glass, and non-weapon optics are not reworked.

All the callout rings are review ink. No scenes, fitted points, rules or kit parts were edited.
