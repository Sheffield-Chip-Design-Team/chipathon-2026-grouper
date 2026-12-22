# Sign-off PDK for the GF180 checks. Source it from bash: `. hw/pd/pdk.sh` (REPO = repo root, optional).
#
# The PDK is open_pdks gf180mcuD 354ca965, the commit the wafer.space project template pins
# (PDK_COMMIT in its Makefile, installed with Ciel). wafer.space's own gf180mcu repo (tag 1.8.0,
# open_pdks 40cee970 underneath) is retired: its README says all changes went to open_pdks.
# Timing libraries, LEFs and OpenRCX rules are the same in both; the DRC/LVS decks and the
# clkbuf_1/endcap SPICE differ, so sign-off has to run on this one.
#
# PDK_ROOT set: used as given. Unset: the first of the candidates below whose gf180mcuD/SOURCES
# names PDK_COMMIT. Either way the SOURCES commit is checked; PDK_ANY=1 accepts another PDK.
PDK_COMMIT=${PDK_COMMIT:-354ca965b3ea7bc881dc849e27f00d1e1d7a2376}
# PDK and the cell library are fixed: EDAs env.sh exports PDK=sky130A, and these scripts are GF180 only.
export PDK=gf180mcuD STD_CELL_LIBRARY=gf180mcu_fd_sc_mcu7t5v0
_pdk_ok() { [ -f "$1/$PDK/SOURCES" ] && grep -q "$PDK_COMMIT" "$1/$PDK/SOURCES"; }
if [ -z "${PDK_ROOT:-}" ]; then
    for _c in ${REPO:+"$REPO/gf180mcu"} "$HOME/.ciel" "$HOME/Documents/EDAs/pdks" /foss/pdks; do
        _pdk_ok "$_c" && { PDK_ROOT=$_c; break; }
    done
    [ -n "${PDK_ROOT:-}" ] || { echo "pdk.sh: no $PDK at open_pdks ${PDK_COMMIT:0:8} found; set PDK_ROOT (make clone-pdk installs it)" >&2; return 1 2>/dev/null || exit 1; }
fi
export PDK_ROOT
if ! _pdk_ok "$PDK_ROOT"; then
    _src=$(head -1 "$PDK_ROOT/$PDK/SOURCES" 2>/dev/null || echo "no SOURCES file")
    if [ -n "${PDK_ANY:-}" ]; then
        echo "pdk.sh: WARNING: $PDK_ROOT/$PDK is '$_src', not open_pdks ${PDK_COMMIT:0:8} (PDK_ANY set)" >&2
    else
        echo "pdk.sh: $PDK_ROOT/$PDK is '$_src', not open_pdks ${PDK_COMMIT:0:8}; set PDK_ROOT, or PDK_ANY=1 to accept it" >&2
        return 1 2>/dev/null || exit 1
    fi
fi
echo "PDK: $PDK_ROOT/$PDK ($(head -1 "$PDK_ROOT/$PDK/SOURCES"))"
unset _c _src
