#!/usr/bin/env python3
"""Derive a CTS trial from the current ACE config without copying an old floorplan."""
import argparse
import hashlib
import json
from pathlib import Path
import re

PROFILES = {
    's8': {'CTS_SINK_BUFFER_MAX_CAP_DERATE_PCT': 5,
           'CTS_SINK_CLUSTERING_SIZE': 40, 'CTS_SINK_CLUSTERING_MAX_DIAMETER': 120},
    's4': {'CTS_SINK_BUFFER_MAX_CAP_DERATE_PCT': 100,
           'CTS_SINK_CLUSTERING_SIZE': 40, 'CTS_SINK_CLUSTERING_MAX_DIAMETER': 120},
}


def generate(base: Path, output: Path, profile: str) -> None:
    if base.resolve() == output.resolve():
        raise ValueError('the base configuration must not be overwritten')
    if base.resolve().parent != output.resolve().parent:
        raise ValueError('write beside the base config to preserve dir:: references')
    original = base.read_text()
    text = original
    for key, value in PROFILES[profile].items():
        pattern = rf'^{key}:.*$'
        count = len(re.findall(pattern, text, re.M))
        if count > 1:
            raise ValueError(f'duplicate base setting: {key}')
        text = re.sub(pattern, f'{key}: {value}', text, flags=re.M) if count else text + f'\n{key}: {value}\n'
    header = (f'# GENERATED experimental CTS profile {profile}; dummy loads must be disabled by pnr_cts_trial.sh.\n'
              '# Inherited signoff comments describe the base layout, not this trial.\n'
              f'# Base {base.name} sha256 {hashlib.sha256(original.encode()).hexdigest()}\n')
    output.write_text(header + text)
    print(json.dumps({'profile': profile, 'base': str(base), 'output': str(output),
                      'overrides': PROFILES[profile], 'dummy_loads': False}))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('profile', choices=PROFILES)
    parser.add_argument('--base', type=Path, default=Path(__file__).resolve().parents[1] / 'config_ace_hz.yaml')
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    generate(args.base, args.output, args.profile)
