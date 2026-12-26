# rh4c compared with the previous layout (signoff7)

Each layer of `ace_hz_rh4c` compared with the one it replaced on `main` (`ace_hz_em_signoff7`) by a geometric XOR:
grey is unchanged, **green** is only in rh4c, **magenta** is only in signoff7. The SRAM macros and the power network are
untouched; the changes are the re-placed standard cells, the new clock tree and the rerouted signals. In the Metal5 and
via images the coloured shapes are widened (2 µm and 1.5 µm) so that single wires stay visible; the areas are not.

| Layer | Unchanged | Added in rh4c | Removed from signoff7 |
|---|---|---|---|
| Cells (COMP) and Metal1 | 89 % | 164k µm² | 166k µm² |
| Metal2 | 86 % | 137k µm² | 137k µm² |
| Metal3 | 88 % | 120k µm² | 130k µm² |
| Metal4 | 74 % | 101k µm² | 103k µm² |
| Metal5 | 88 % | 69k µm² | 58k µm² |
| Vias 1-5 | 75 % | 13k µm² | 13k µm² |

"Unchanged" is the share of signoff7's area on that layer still in rh4c; most of it is the SRAM macros and the
power grid, which did not move.

| Cells and Metal1 | Metal2 | Metal3 |
|---|---|---|
| <img src="layer_COMP_M1.png" width="260" alt="Cells and Metal1 differences"> | <img src="layer_M2.png" width="260" alt="Metal2 differences"> | <img src="layer_M3.png" width="260" alt="Metal3 differences"> |
| **Metal4** | **Metal5** | **Vias** |
| <img src="layer_M4.png" width="260" alt="Metal4 differences"> | <img src="layer_M5.png" width="260" alt="Metal5 differences"> | <img src="vias.png" width="260" alt="Via differences"> |

The power network, from the two DEFs: all 817 VDD/VSS wires, 11,648 vias and the 12 supply fingers are the same.

<p align="center"><img src="power.png" width="640" alt="Power network differences: none"></p>
