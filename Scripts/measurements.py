"""Build the read-only SPL table from matched REW calibration runs."""
import csv
import json
import math
from pathlib import Path
import sys

root = Path(__file__).resolve().parents[1]


def records(path):
    with path.open(newline='') as stream:
        return list(csv.DictReader(stream))


def snapshot(solo):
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
    dry['Sub'] = solo
    return dict(date='2027-01-02', eqOn=wet, eqOff=dry)


def readings(folder):
    lines = (folder / 'SPL.txt').read_text().splitlines()
    assert lines[8].split()[:2] == ['Time[s]', 'LCS']
    values = [tuple(map(float, r.split()[:2])) for r in lines[9:] if r.strip()]
    intervals = [r.split() for r in (folder / 'intervals.txt').read_text().splitlines()]
    assert len(intervals) % 2 == 0
    for a, b in zip(intervals[::2], intervals[1::2]):
        assert a[0] == b[0] and a[1] == 'start' and b[1] == 'end'
        # The last dry phantom bass run was repeated after the background fell.
        if a[0] == 'phantom41Alt0-matched' and float(a[3]) > 65:
            continue
        end = float(b[2])
        assert 5.6 < end - float(a[2]) < 7.4
        if a[0].startswith('solo-'):
            samples = [v for t,v in values if end-2 < t <= end]
        else:
            samples = [v for t,v in values if end-1.05 <= t <= end-0.05]
        assert len(samples) >= 5
        mean = 10 * math.log10(sum(10**(s/10) for s in samples)/len(samples))
        yield a[0], round(mean, 2), float(a[-1]) if folder.name in ('final', 'work', 'ref83') else -12


def simultaneous():
    folder = root.parent / 'measurements/modes_20270102'
    result = dict(date='2027-01-02',levelDB=-12,eqOn={},eqOff={},verifiedEQ={},verifiedDry={})
    for key, reading, gain in readings(folder):
        if key.endswith('v'):  # initial verification, superseded by the live fader run
            continue
        result['eqOn' if key[-1]=='1' else 'eqOff'][key[:-1]] = reading
    solo = None
    for name, reading, gain in readings(folder / 'final'):
        key, stage = name.split('-')
        if key == 'solo':
            if stage == 'original':
                assert gain == 0
                solo = reading
            continue
        on = key[-1] == '1'
        reference = result['eqOn' if on else 'eqOff']
        if stage == 'base':
            assert gain == -12
            reference[key[:-1]] = reading
        else:
            assert stage == 'matched'
            target = min(min(result['eqOn'].values()), min(result['eqOff'].values()))
            assert abs(gain - (-12 + target - reference[key[:-1]])) < .001
            result['verifiedEQ' if on else 'verifiedDry'][key[:-1]] = reading
    assert solo and len(result['eqOn']) == 9
    for group in ('eqOff','verifiedEQ','verifiedDry'):
        assert result['eqOn'].keys() == result[group].keys()
    work = {'masterDB': -1.5, 'matched': {}, 'unity': {}}
    for name, value, gain in readings(folder / 'work'):
        key, stage = name.split('-')
        assert key.endswith('1')
        mode = key[:-1]
        if stage == 'base':
            assert gain == 0
            work['unity'][mode] = value
        else:
            assert stage == 'matched'
            assert abs(gain - (work['masterDB'] + target - result['eqOn'][mode])) < .001
            work['matched'][mode] = value
    assert len(work['matched']) == 6 and len(work['unity']) == 2
    result['work'] = work
    # The master is at the centre detent. Apply only the inter-mode trim.
    centre = {'eqOn': {}, 'eqOff': {}}
    for name, value, gain in readings(folder / 'ref83'):
        key, stage = name.split('-')
        table = 'eqOn' if key[-1] == '1' else 'eqOff'
        mode = key[:-1]
        assert stage == 'matched' and abs(gain - (target-result[table][mode])) < .001
        centre[table][mode] = value
    assert centre['eqOn'].keys() == centre['eqOff'].keys() == result['eqOn'].keys()
    result['centre'] = centre
    return result, solo


if __name__ == '__main__':
    combined, solo = simultaneous()
    for filename, data in [('measurements.json',snapshot(solo)),('combined.json',combined)]:
        path = root / 'Resources' / filename
        if '--check' in sys.argv:
            if json.loads(path.read_text()) != data:
                sys.exit(f'{filename} differs from REW logs')
            print(f'{filename} verified against REW logs.')
        else:
            path.write_text(json.dumps(data, indent=2, allow_nan=False) + '\n')
