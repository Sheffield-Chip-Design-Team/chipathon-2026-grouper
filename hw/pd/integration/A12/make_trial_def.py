#!/usr/bin/env python3
"""Add placeholder JTAG pins to the ACE2 DEF template, on the unused east edge.

For the Hazard3 trial only. Replace with the real 32-pad DEF when there is one.
The pin shapes are copied from the uart_rx (input) and uart_tx (output) pads.
"""
import re, pathlib

here = pathlib.Path(__file__).parent / 'project_defs/ACE2'
text = (here / 'A12_ACE2.def').read_text()
pins = {p.split()[1]: p for p in re.split(r'\n(?=- )', text[text.index('\nPINS '):text.index('END PINS')]) if p.startswith('- ')}

def clone(src, dst, dy):
    def move(m):
        x0, y0, x1, y1 = map(int, m.groups())
        return f'( {447000 - x1} {y0 + dy} ) ( {447000 - x0} {y1 + dy} )'
    body = pins[src].rstrip().replace(src, dst)
    return re.sub(r'\( (\d+) (\d+) \) \( (\d+) (\d+) \)', move, body)

new = []
for i, name in enumerate(['jtag_tck', 'jtag_tms', 'jtag_tdi']):
    for sfx in ['', '_PU', '_PD']:
        new.append(clone('uart_rx' + sfx, name + sfx, i * 20000))   # 100 um pitch
for sfx in ['OUT', 'OE', 'CS', 'SL', 'IE', 'PU', 'PD', 'PDRV0', 'PDRV1', 'IN']:
    new.append(clone('uart_tx_' + sfx, 'jtag_tdo_' + sfx, 0))

count = int(re.search(r'\nPINS (\d+)', text).group(1))
text = re.sub(r'\nPINS \d+', f'\nPINS {count + len(new)}', text)
text = text.replace('END PINS', '\n'.join(new) + '\nEND PINS')
(here / 'A12_ACE2_trial_jtag.def').write_text(text)
print(f'added {len(new)} pins')
