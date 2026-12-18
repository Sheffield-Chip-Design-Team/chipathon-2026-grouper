Title: LU.4c_LV markers in ypredec1_3v1024x8m81 (fab DRC, sram1024x8m8wm1)

The GF fab DRC run by the SSCS Chipathon 2026 organisers (sscs-ose/sscs-chipathon-2026#213) flags `LU.4c_LV` (max N-well tap distance 15 um to PCOMP inside N-well) on 14 PCOMP edges in `ypredec1_3v1024x8m81`, cell coordinates:

- PMOS at (31.935-37.095) and (37.655-42.815) x (16.535-19.18) and (24.35-27.04) um; edges flagged from x ~33.0 um rightwards.

The N-well (0.97,15.935)-(43.64,27.47) contains a 24-contact N+ strip at (20.175,21.505)-(43.14,22.065) tied to VDD, 2.3-5 um from every flagged edge, but the fab deck apparently does not count it: the flagged region begins ~18.5 um from the column tap at x 14.08-14.615. The open KLayout deck has no LU rules, so this was not visible in open-source sign-off.

Possible fixes: a column-style VDD tap (like those at x 2.24 / 8.16 / 14.08) near x ~43 um or between the PMOS groups, or whatever change makes the deck accept the strip.
