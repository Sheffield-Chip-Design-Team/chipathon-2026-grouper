#!/usr/bin/env python3
"""Execute the real SDC derate commands with Tcl, including integer inputs."""
from pathlib import Path
import re
import subprocess
import unittest

SDC = Path(__file__).resolve().parents[1] / 'grouper_chip_core.sdc'


class TimingDerateTest(unittest.TestCase):
    def test_integer_and_fractional_percentages(self):
        commands = re.findall(r'^set_timing_derate -(?:early|late) .+$', SDC.read_text(), re.M)
        self.assertEqual(len(commands), 2)
        for value in ['0', '5', '5.0', '2.5']:
            with self.subTest(percentage=value):
                script = ('proc set_timing_derate {mode factor} {puts "$mode $factor"}\n'
                          f'set ::env(TIME_DERATING_CONSTRAINT) {{{value}}}\n'
                          + '\n'.join(commands) + '\n')
                result = subprocess.run(['tclsh'], input=script, text=True,
                                        capture_output=True, check=True)
                self.assertEqual(result.stderr, '')
                factors = dict(line.split() for line in result.stdout.splitlines())
                self.assertAlmostEqual(float(factors['-early']), 1.0 - float(value) / 100)
                self.assertAlmostEqual(float(factors['-late']), 1.0 + float(value) / 100)


if __name__ == '__main__':
    unittest.main()
