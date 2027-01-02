"""Offline tests only. All curves are synthetic and temporary."""
import math
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Scripts"))
import fit_sub as fs


def trace(offset=0, notch=0, tilt=0, gain=0):
    rows = ["* Measurement data measured by REW fixture", "* Freq(Hz) SPL(dB) Phase(degrees)"]
    for i in range(500):
        hz = 30 * 2**(i/96)
        dip = notch * math.exp(-.5*(math.log2(hz/80)/.15)**2)
        db = 80 + offset + gain - dip + (tilt if hz < 60 else 0)
        rows.append(f"{hz:.6f} {db:.3f} 0")
    return "\n".join(rows) + "\n"


class TestRank(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.all = self.root / "REW.txt"
        self.table = self.root / "results.csv"

    def load(self, rows):
        self.table.write_text(",".join(fs.FIELDS) + "\n" + rows, encoding="utf-8")
        return fs.rank(self.table)

    def test_rank_prefers_smooth_and_matched(self):
        self.all.write_text(trace(notch=13)+trace(.12)+trace(.1, tilt=6)+trace(0, tilt=6)+trace()+trace(.1))
        output = self.load("80,normal,0,0,REW.txt#1,REW.txt#2\n"
                           "70,normal,0,0,REW.txt#3,REW.txt#4\n"
                           "90,inverted,0,0,REW.txt#5,REW.txt#6\n")
        self.assertEqual(output['results'][0]['crossover_hz'], 90)
        self.assertEqual(output['results'][0]['score'], 0.)
        self.assertGreater(max(row['dip_db'] for row in output['results']), 8)
        self.assertFalse(output["warnings"])

    def test_warn_single_and_bad(self):
        self.all.write_text(trace(0, notch=13)+trace(.1))
        result = self.load("80,normal,0,0,REW.txt#1,REW.txt#2")
        self.assertGreaterEqual(len(result['warnings']), 2)

    def test_inconsistent_reference(self):
        self.all.write_text(trace()+trace(.1)+trace(gain=3)+trace(.12))
        with self.assertRaisesRegex(ValueError, 'reference level'):
            self.load("80,normal,0,0,REW.txt#1,REW.txt#2\n"
                      "70,normal,0,0,REW.txt#3,REW.txt#4")

    def test_duplicate_trace_and_missing_selector(self):
        self.all.write_text(trace()+trace(.1))
        with self.assertRaisesRegex(ValueError, "identical"):
            self.load("80,normal,0,0,REW.txt#1,REW.txt#1")
        with self.assertRaisesRegex(ValueError, "specify trace"):
            self.load("80,normal,0,0,REW.txt,REW.txt#2")
        with self.assertRaisesRegex(ValueError, "out of range"):
            self.load("80,normal,0,0,REW.txt#0,REW.txt#2")

    def test_reused_export_and_missed_trial(self):
        self.all.write_text(trace() + trace(.1) + trace(.2))
        with self.assertRaisesRegex(ValueError, "reused"):
            self.load("80,normal,0,0,REW.txt#1,REW.txt#2\n"
                      "70,normal,0,0,REW.txt#3,REW.txt#2")
        with self.assertRaisesRegex(ValueError, "missing field"):
            self.load("80,normal,0,0,REW.txt#1,")

    def test_reject_bad_data(self):
        for bad in ["40 80\n70 81", "30 81\n40 80\n800 80", "35 70\n35 71", "35 NaN", "35 inf"]:
            self.all.write_text(bad)
            with self.assertRaises(ValueError):
                fs.curve(self.root, self.all.name)
        with self.assertRaises(ValueError):
            self.load("80,inverted,NaN,0,REW.txt,REW.txt")


if __name__ == "__main__":
    unittest.main()
