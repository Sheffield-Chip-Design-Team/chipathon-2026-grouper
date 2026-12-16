#!/usr/bin/env python3
"""Install the PG-aware placement guard in a private LibreLane script copy."""
import argparse
from pathlib import Path
import shutil

MARKER = '# grouper diode_pdn_guard v1'
LOAD = 'source $::env(SCRIPTS_DIR)/openroad/diode_pdn_guard.tcl'


def install(directory: Path) -> None:
    changes = {}
    for name in ['gpl.tcl', 'antenna_repair.tcl', 'drt.tcl']:
        path = directory / name
        original = path.read_text()
        if MARKER in original:
            continue
        anchor = 'read_current_odb\n'
        if original.count(anchor) != 1:
            raise RuntimeError(f'{path}: expected exactly one read_current_odb anchor')
        commands = ['diode_pdn::reserve'] if name == 'gpl.tcl' else [
            'diode_pdn::require_reserved', f'diode_pdn::check before_{name[:-4]}']
        injected = anchor + '\n' + MARKER + '\n' + LOAD + '\n' + '\n'.join(commands) + '\n'
        updated = original.replace(anchor, injected)
        if name == 'antenna_repair.tcl':
            anchor = 'log_cmd repair_antennas {*}$arg_list'
            if updated.count(anchor) != 1:
                raise RuntimeError(f'{path}: antenna insertion anchor changed')
            updated = updated.replace(anchor, anchor + '\ndiode_pdn::check after_global_route_antenna_repair')
        elif name == 'drt.tcl':
            anchor = 'set diodes_inserted [log_cmd repair_antennas {*}$arg_list]'
            if updated.count(anchor) != 1:
                raise RuntimeError(f'{path}: post-route antenna insertion anchor changed')
            updated = updated.replace(anchor, anchor + '\n        diode_pdn::check after_detailed_route_antenna_repair')
            anchor = 'write_views'
            if updated.count(anchor) != 1:
                raise RuntimeError(f'{path}: final detailed-route write anchor changed')
            updated = updated.replace(anchor, 'diode_pdn::check final_detailed_route\n' + anchor)
        changes[path] = updated
    # Validate all anchors before changing any scripts.
    shutil.copyfile(Path(__file__).with_name('diode_pdn_guard.tcl'), directory / 'diode_pdn_guard.tcl')
    for path, text in changes.items():
        path.write_text(text)
    print(f'patch_diode_pdn_guard: installed, {len(changes)} scripts updated')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('script_directory', type=Path)
    install(parser.parse_args().script_directory)
