# SUPERSEDED (18 Dec 2026): config_ace_hz.yaml builds the bridges in the odb
# (pdn_cfg_ace_hz.tcl -> eco/ace_pdn_west.tcl). Do not run this on that GDS.
# Kept for the earlier signed-off layouts that used it.
"""Bridge the ACE template's west-edge VDD/VSS fingers into the core ring.

The chipathon ACE project DEF (hw/pd/integration/A12/project_defs/ACE/A12_ACE.def)
lands the padframe's supplies on our west edge as twelve Metal2 fingers,
x 0..1 um: six VSS (y 16.36..88.64) and six VDD (y 116.36..188.64).
Odb.ApplyDEFTemplate never copies power pins, so nothing in the LibreLane flow
connects to them. This adds the connection to the flow's streamout, the same
way Trouper ships A40 (chipathon-2026-trouper tools/build_a40_pdn_bridges.py):

  VSS  Metal2 x 0..ring_outer_x2, via2 + via3 stacks onto the OUTER Metal4 ring
  VDD  Metal2 x 0..ring_inner_x2 (under the VSS ring), via2 + via3 stacks onto
       the INNER Metal4 ring

config_ace.yaml builds that ring (PDN_CORE_RING, 5 um wide, 2 um spacing and
offset, 27-site left margin), which puts it at VSS x 1.12..6.12 and VDD
x 8.12..13.12 on the west side. config_ace.yaml's ROUTING_OBSTRUCTIONS keep
signal Metal2/Metal3 out of this band, and only Metal2/Metal3 -- blocking
Metal4 there would make the PDN generator cut the ring the bridges land on
(Trouper jobs 5674/5681).

Only geometry is added: no cell is imported or moved. The script refuses to
write unless each via stack lands on Metal4 that is already in the layout, i.e.
on the ring it is meant for.

LVS caveat (also Trouper's): LVS runs on the flow streamout, not on this
output, so it never sees the bridges. Run KLayout DRC on the bridged GDS, and
check ring continuity through the bridge band, before shipping it.

    klayout -b -r librelane/classic/scripts/build_ace_pdn_bridges.py \
        -rd macro_gds=<run>/final/gds/grouper_soc_chip_core.gds \
        -rd template_def=hw/pd/integration/A12/project_defs/ACE/A12_ACE.def \
        -rd output_gds=<run>/bridges/grouper_soc_chip_core.gds
"""
import re

import pya

macro_gds = globals()["macro_gds"]
template_def = globals()["template_def"]
output_gds = globals()["output_gds"]

# West-side ring, um. Re-derive from the GeneratePDN DEF if PDN_CORE_RING_* or
# LEFT_MARGIN_MULT change.
RING = {"VSS": (1.12, 6.12), "VDD": (8.12, 13.12)}

LAYERS = {"m2": 36, "via2": 38, "m3": 42, "via3": 40, "m4": 46}

# GF180 generated-via geometry, nm (as Trouper's script).
CUT_HALF = 130
CUT_PITCH = 620
ENC_ALONG, ENC_ACROSS = 60, 10  # "VV": vertical-preferred landing


def nm(um):
    return int(round(um * 1000))


def fingers(def_path):
    """Return {net: [(y1_nm, y2_nm), ...]} for the x=0 Metal2 power fingers."""
    text = open(def_path).read()
    units = int(re.search(r"UNITS DISTANCE MICRONS (\d+)", text).group(1))
    out = {}
    for net in ("VDD", "VSS"):
        block = re.search(r"- %s \+ NET.*?\+ FIXED" % net, text, re.S).group(0)
        boxes = re.findall(
            r"LAYER Metal2 \( (\d+) (\d+) \) \( (\d+) (\d+) \)", block)
        spans = []
        for x1, y1, x2, y2 in boxes:
            assert int(x1) == 0, "%s finger not on the west edge" % net
            spans.append((nm(int(y1) / units), nm(int(y2) / units)))
        assert len(spans) == 6, "%s: expected 6 fingers, got %d" % (net, len(spans))
        out[net] = sorted(spans)
    return out


def via_array(cell, layout, cut, lower, upper, cx, cy, width, height):
    """Largest cut array that fits width x height (nm) with its enclosures."""
    cols = max(1, (width - 2 * (CUT_HALF + ENC_ACROSS)) // CUT_PITCH + 1)
    rows = max(1, (height - 2 * (CUT_HALF + ENC_ALONG)) // CUT_PITCH + 1)
    for c in range(cols):
        for r in range(rows):
            x = cx + (2 * c - cols + 1) * CUT_PITCH // 2
            y = cy + (2 * r - rows + 1) * CUT_PITCH // 2
            cell.shapes(layout.layer(cut, 0)).insert(
                pya.Box(x - CUT_HALF, y - CUT_HALF, x + CUT_HALF, y + CUT_HALF))
    ox = (cols - 1) * CUT_PITCH // 2 + CUT_HALF + ENC_ACROSS
    oy = (rows - 1) * CUT_PITCH // 2 + CUT_HALF + ENC_ALONG
    for layer in (lower, upper):
        cell.shapes(layout.layer(layer, 0)).insert(
            pya.Box(cx - ox, cy - oy, cx + ox, cy + oy))
    return cols * rows


layout = pya.Layout()
layout.read(macro_gds)
assert abs(layout.dbu - 0.001) < 1e-12, layout.dbu
top = layout.top_cell()
m4 = pya.Region(top.begin_shapes_rec(layout.layer(LAYERS["m4"], 0)))

cuts = 0
for net, spans in fingers(template_def).items():
    rx1, rx2 = nm(RING[net][0]), nm(RING[net][1])
    for y1, y2 in spans:
        cy = (y1 + y2) // 2
        # The via stack must land on ring metal that is already there.
        landing = pya.Region(pya.Box(rx1, y1, rx2, y2))
        assert (landing - m4).is_empty(), (
            "%s bridge at y %.2f..%.2f: no Metal4 ring under x %.2f..%.2f"
            % (net, y1 / 1000, y2 / 1000, rx1 / 1000, rx2 / 1000))
        top.shapes(layout.layer(LAYERS["m2"], 0)).insert(pya.Box(0, y1, rx2, y2))
        for cut, lower, upper in (("via2", "m2", "m3"), ("via3", "m3", "m4")):
            cuts += via_array(top, layout, LAYERS[cut], LAYERS[lower], LAYERS[upper],
                              (rx1 + rx2) // 2, cy, rx2 - rx1, y2 - y1)

layout.write(output_gds)
print("wrote %s dbu %.3f with 6 VDD and 6 VSS bridges (%d cuts)"
      % (output_gds, layout.dbu, cuts))
