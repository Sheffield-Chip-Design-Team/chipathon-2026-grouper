#!/usr/bin/env python3
"""Regression checks for opt-in CTS profiles and executable Tcl patching."""
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

from make_cts_trial import PROFILES, generate
from patch_cts_icg import patch

BASE = Path(__file__).resolve().parents[1] / 'config_ace_hz.yaml'
TCL = '''namespace eval ord {proc get_db_block {} {return block}}
proc block {method} {return {}}
proc all_clocks {} {return {}}
proc log_cmd {command args} {puts "CTS_ARGS $args"}
set arg_list {}
log_cmd clock_tree_synthesis {*}$arg_list
'''


class CTSTrialTest(unittest.TestCase):
    def test_default_keeps_dummy_load_policy(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'cts.tcl'
            path.write_text(TCL)
            patch(path)
            result = subprocess.run(['tclsh', str(path)], text=True, capture_output=True, check=True)
            self.assertEqual(result.stderr, '')
            self.assertEqual(result.stdout.strip(), 'CTS_ARGS')
            self.assertIn('icg_clk_nets', path.read_text())

    def test_no_dummy_switch_executes_once_and_is_idempotent(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'cts.tcl'
            path.write_text(TCL)
            patch(path)
            patch(path, no_dummy_loads=True)
            first = path.read_bytes()
            patch(path, no_dummy_loads=True)
            self.assertEqual(first, path.read_bytes())
            result = subprocess.run(['tclsh', str(path)], text=True, capture_output=True, check=True)
            self.assertEqual(result.stderr, '')
            self.assertIn('CTS_ARGS -dont_use_dummy_load', result.stdout)
            self.assertEqual(result.stdout.count('-dont_use_dummy_load'), 1)

    def test_profiles_preserve_every_other_base_setting(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory) / BASE.name
            base.write_bytes(BASE.read_bytes())
            original = base.read_text()
            for profile, overrides in PROFILES.items():
                with self.subTest(profile=profile):
                    output = base.with_name(f'{profile}.yaml')
                    generate(base, output, profile)
                    trial = '\n'.join(output.read_text().splitlines()[3:])
                    expected = original
                    for key, value in overrides.items():
                        self.assertEqual(re.findall(rf'^{key}:\s*(\d+)\s*$', trial, re.M), [str(value)])
                        trial = re.sub(rf'^{key}:.*\n?', '', trial, flags=re.M)
                        expected = re.sub(rf'^{key}:.*\n?', '', expected, flags=re.M)
                    self.assertEqual(trial.strip(), expected.strip())
                    self.assertEqual(base.read_text(), original)


if __name__ == '__main__':
    unittest.main()
