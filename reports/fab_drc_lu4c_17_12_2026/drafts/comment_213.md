Thanks for the v8-6 fab DRC. A12 (Grouper) here, about our only item, `LU.4c_LV` (14 edges).

All 14 markers are inside the SRAM macro `gf180mcu_ocd_ip_sram__sram1024x8m8wm1`, cell `ypredec1_3v1024x8m81` (the Y pre-decoder), so they repeat in each of our eight macro instances. None are in our own logic.

What we see in the macro GDS:

- The flagged PMOS diffusions (cell x 33.0-42.8 um, y 16.5-19.2 and 24.35-27.04 um) sit in an N-well that has an N+ tap strip running between the two PMOS rows: (20.175, 21.505)-(43.14, 22.065) um, 24 contacts, connected to VDD through metal. Every flagged edge is 2.3-5.0 um from that strip.
- The flagged region instead starts ~18.5 um from the nearest column tap (x 14.6 um), which suggests the deck does not recognise the strip as an N-well tap.

- We checked LU.4 as worded in the design manual (tap = contacted N+ inside the N-well) with a KLayout script: 0 violations on the macro and on our whole block. The same script with a 1 um limit flags thousands of edges, so it does fire. The open KLayout deck has no latch-up rules, so this was the only way to check locally.

Questions:

1. Can you tell us what the deck requires of an N-well tap (for example contact count, shape, or a separate M1 connection), so the strip can be made to count? Or
2. Can this be waived as a tap-recognition artefact of the macro, since a VDD tap is within 5 um of every flagged edge?

We'd rather not modify the SRAM macro without being able to run the fab deck on the result. We are also reporting it to the macro's maintainers (RTimothyEdwards/gf180mcu_ocd_ip_sram).
