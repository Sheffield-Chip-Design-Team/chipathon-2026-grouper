#!/bin/bash
# prep_cells.sh - build a copy of the gf180mcu std-cell models whose flip-flops
# power up as 0, 1 or a random value. The PDK files are never edited.
#
#   PDK_ROOT=/foss/pdks hw/pd/gl/prep_cells.sh <out_dir>
#
# Writes <out_dir>/gf180mcu_cells.v. Choose the value at simulation run time:
#   +flop_init=0 | 1 | random      (default 0)
#   +flop_seed=N                   (default 1; random only, repeatable per seed)
#
# Why: ~2000 flops in the netlist have no reset. In silicon each wakes as a 0 or
# a 1; in simulation it wakes as X, which spreads further than real hardware
# would. A design must pass with 0, 1 and random: passing with only one means it
# depends on a flop it never wrote.
#
# The vendor flop UDPs are replaced by behavioural flops (an `initial` inside the
# UDP is lost at time 0). The value is applied once, so an X captured later still
# propagates. Latches and clock gates keep the vendor model. The specify blocks
# live in the outer cells and are untouched, so SDF annotation still works.
set -euo pipefail

OUT=${1:?usage: prep_cells.sh <out_dir>}
PDK=${PDK:-gf180mcuD}
SCL=${STD_CELL_LIBRARY:-gf180mcu_fd_sc_mcu7t5v0}
V=${PDK_ROOT:?PDK_ROOT is not set}/$PDK/libs.ref/$SCL/verilog
[ -f "$V/primitives.v" ] && [ -f "$V/$SCL.v" ] || { echo "FATAL: no cell models at $V" >&2; exit 1; }
mkdir -p "$OUT"

python3 - "$V/primitives.v" "$V/$SCL.v" "$OUT/gf180mcu_cells.v" <<'PY'
import re, sys
prim, lib, dst = sys.argv[1:4]

INIT = '''
  reg q, last_clk, init_bit;
  reg [8*8:1] mode;
  reg [8*256:1] path;
  integer seed, i;
  reg [31:0] hash;
  initial begin
    if (!$value$plusargs("flop_init=%s", mode)) mode = "0";
    if (!$value$plusargs("flop_seed=%d", seed)) seed = 1;
    if (mode == "0") init_bit = 1'b0;
    else if (mode == "1") init_bit = 1'b1;
    else if (mode == "random") begin
      $sformat(path, "%m");
      hash = 32'h811c9dc5 ^ seed;
      for (i = 0; i < 256; i = i + 1)
        if (path[8*i+1 +: 8] != 0) hash = (hash ^ path[8*i+1 +: 8]) * 32'h01000193;
      init_bit = ^(hash & 32'h5a3c9600);
    end else begin
      $display("FATAL: +flop_init must be 0, 1 or random"); $finish;
    end
    q = init_bit;
  end
'''

count = 0
def behavioural(m):
    global count
    head, ports = m[1], [p.strip() for p in m[2].split(',')]
    clk = 'CLKN' if 'CLKN' in ports else 'CLK'
    old, new = ("1'b1", "1'b0") if clk == 'CLKN' else ("1'b0", "1'b1")
    data = '(SE ? SI : D)' if 'SE' in ports else 'D'
    rn, sn = 'RN' in ports, 'SETN' in ports
    off = ' && '.join(([f"RN !== 1'b0"] if rn else []) + ([f"SETN !== 1'b0"] if sn else []))
    guard = f'if ({off}) ' if off else ''
    body = INIT + f'''
  // Only a clean edge clocks the flop, so settling out of X at start-up does not.
  always @({clk}) begin
    if (last_clk === {old} && {clk} === {new}) begin {guard}q <= {data}; end
    else if (last_clk === {old} && {clk} === 1'bx && q !== {data}) q <= 1'bx;
    last_clk = {clk};
  end
'''
    if rn or sn:
        arms = ([f"if (RN === 1'b0) q <= 1'b0;"] if rn else []) + ([f"if (SETN === 1'b0) q <= 1'b1;"] if sn else [])
        body += f"  always @({' or '.join((['RN'] if rn else []) + (['SETN'] if sn else []))}) {' else '.join(arms)}\n"
    body += '  buf (Q, q);\n'
    count += 1
    # keep the port and direction declarations, drop the vendor gate netlist
    decls = ''.join(l + '\n' for l in head.splitlines() if re.match(r'\s*(`|module|input|output|inout)', l))
    return decls + body + 'endmodule'

src = open(lib).read()

def rewrite(m):
    block = m[0]
    ports = re.findall(r'module \w+_func\(([^)]*)\)', block)[-1]   # last: the no-power-pins header
    return behavioural({1: block[:-len('endmodule')], 2: ports})

src, n = re.subn(r'module \w+__s?dff\w*_func\(.*?endmodule', rewrite, src, flags=re.S)
if not count:
    sys.exit('FATAL: no flip-flop models rewritten - check the library layout')
# Icarus cannot compile `ifnone` on an edge-sensitive path (XOR/adder cells).
# Drop those fallback arcs; this only matters for SDF delay sims.
src, dropped = re.subn(r'\n[ \t]*ifnone[ \t]*\n(?:[ \t]*//[^\n]*\n)*[ \t]*\((?:pos|neg)edge[^;]*;', '', src)
open(dst, 'w').write(open(prim).read() + src)
print(f'prep_cells: wrote {dst} ({count} flip-flop models, {dropped} edge ifnone arcs dropped)')
PY
