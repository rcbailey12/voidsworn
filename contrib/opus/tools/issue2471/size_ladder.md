# Issue 2471: drawn length per class, before and after

Board units; one hex across is 17.32. **Old** is the pre-playtest law (1.6 times class length). **First PR** is PR 2481's first curve (5ee50fa9). **Now** is the ladder curve after Ryan's Nov 30 note ("powerful and distinct"). Hexes and the step over the class below are for Now.


## Directorate (hegemony)

| Class | Old | First PR | Now | Now in hexes | Step over the class below |
|---|---|---|---|---|---|
| Frigate | 10.40 | 10.40 | 10.26 | 0.59 |  |
| Destroyer | 15.20 | 15.20 | 15.00 | 0.87 | x1.46 |
| Cruiser | 23.20 | 17.32 | 17.30 | 1.00 | x1.15 |
| Battleship | 33.60 | 21.65 | 20.00 | 1.15 | x1.16 |
| Super-dreadnought | 49.60 | 26.85 | 32.00 | 1.85 | x1.60 |

## Sunward Crusade (voidsworn)

| Class | Old | First PR | Now | Now in hexes | Step over the class below |
|---|---|---|---|---|---|
| Frigate | 10.40 | 10.40 | 10.26 | 0.59 |  |
| Destroyer | 15.20 | 15.20 | 15.00 | 0.87 | x1.46 |
| Cruiser | 23.20 | 17.32 | 17.30 | 1.00 | x1.15 |
| Carrier | 26.40 | 18.65 | 18.13 | 1.05 | x1.05 |
| Battleship | 33.60 | 21.65 | 20.00 | 1.15 | x1.10 |
| Dreadnought | 43.20 | 25.46 | 29.60 | 1.71 | x1.48 |

## Ashfall Hullbreakers (corsair)

| Class | Old | First PR | Now | Now in hexes | Step over the class below |
|---|---|---|---|---|---|
| Frigate | 10.40 | 10.40 | 10.26 | 0.59 |  |
| Destroyer | 15.20 | 15.20 | 15.00 | 0.87 | x1.46 |
| Cruiser (A17 hull) | 23.36 | 17.39 | 17.34 | 1.00 | x1.16 |
| Carrier | 26.40 | 18.65 | 18.13 | 1.05 | x1.05 |
| Battle-barge | 41.60 | 25.11 | 29.00 | 1.67 | x1.60 |

## the Chorus

| Class | Old | First PR | Now | Now in hexes | Step over the class below |
|---|---|---|---|---|---|
| Frigate | 10.40 | 10.40 | 10.26 | 0.59 |  |
| Destroyer | 15.20 | 15.20 | 15.00 | 0.87 | x1.46 |
| Cruiser | 23.20 | 17.32 | 17.30 | 1.00 | x1.15 |
| Carrier | 26.40 | 18.65 | 18.13 | 1.05 | x1.05 |
| Bio-titan | 44.80 | 25.81 | 30.20 | 1.74 | x1.67 |

## the Glasswrights (ithar)

| Class | Old | First PR | Now | Now in hexes | Step over the class below |
|---|---|---|---|---|---|
| Frigate | 10.40 | 10.40 | 10.26 | 0.59 |  |
| Destroyer | 15.20 | 15.20 | 15.00 | 0.87 | x1.46 |
| Cruiser | 23.20 | 17.32 | 17.30 | 1.00 | x1.15 |
| Carrier | 26.40 | 18.65 | 18.13 | 1.05 | x1.05 |
| Ark | 41.60 | 25.11 | 29.00 | 1.67 | x1.60 |

## Eclipse (deathless)

| Class | Old | First PR | Now | Now in hexes | Step over the class below |
|---|---|---|---|---|---|
| Frigate | 10.40 | 10.40 | 10.26 | 0.59 |  |
| Destroyer | 15.20 | 15.20 | 15.00 | 0.87 | x1.46 |
| Cruiser | 23.20 | 17.32 | 17.30 | 1.00 | x1.15 |
| Tomb-ark | 44.80 | 25.81 | 30.20 | 1.74 | x1.75 |

Ladder rule now in size_law_check: frigate, destroyer, cruiser, battleship and top tier each at least 15 percent bigger than the step below (carrier sits between cruiser and battleship), and the smallest top-tier ship at least 1.45 battleships. The top tier over a battleship: 29.0 / 20.0 = 1.45 (Battle-barge, Ark) up to 32.0 / 20.0 = 1.60 (Super-dreadnought). The first PR curve gave only 1.16 to 1.24.
