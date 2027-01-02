"""Build the read-only SPL table from matched REW calibration runs."""
import csv
import json
from pathlib import Path
import sys

root = Path(__file__).resolve().parents[1]


def records(path):
    with path.open(newline='') as stream:
        return list(csv.DictReader(stream))


def snapshot():
    main = records(root.parent / 'calibration_5ch/data/levels.csv')
    sub = records(root.parent / 'measurements/T10_20270102/levels.csv')
    trims = {'L': -6.25, 'R': -7.65, 'C': -28.30, 'BL': -15.10, 'BR': -14.90}

    def group(trial):
        rows = [r for r in main if r['trial'] == trial]
        assert len(rows) == len(trims)
        assert {r['channel']: float(r['trim dB']) for r in rows} == trims
        return {r['channel']: float(r['LCS dB']) for r in rows}

    wet = group('82 EQ on')
    dry = group('82 compensated')
    # Direct at -31.5 dB and LFEtest at reduced drive are not EQ bypass runs.
    lfe, = [r for r in sub if r['route'] == 'LFE' and float(r['trim dB']) == -38]
    wet['Sub'] = float(lfe['final 2s energy mean dBC Slow'])
    return dict(date='2027-01-02', eqOn=wet, eqOff=dry)


if __name__ == '__main__':
    path = root / 'Resources/measurements.json'
    data = snapshot()
    if '--check' in sys.argv:
        if json.loads(path.read_text()) != data:
            sys.exit('Measurement snapshot differs from REW logs')
        print('SPL data verified against REW logs.')
    else:
        path.write_text(json.dumps(data, indent=2, allow_nan=False) + '\n')
