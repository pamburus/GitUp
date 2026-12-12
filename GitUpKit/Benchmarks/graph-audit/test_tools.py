#!/usr/bin/env python3
"""End-to-end generator/exporter checks and deliberate validator regressions."""
import copy
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

from validate import validate
from routing import audit

HERE = Path(__file__).resolve().parent


class LayoutTools(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.root = Path(cls.tmp.name)
        cls.repo = cls.make("a", 347)
        output = cls.root / "layout.json"
        subprocess.run([HERE/"export", cls.repo, output], check=True)
        cls.doc = json.loads(output.read_text())

    @classmethod
    def make(cls, name, seed):
        path = cls.root / name
        subprocess.run([HERE/"generate.py", path, "--seed", str(seed), "--commits", "100",
                        "--features", "10", "--markers", "10", "--tags", "5"], check=True)
        return path

    def test_seed_and_size(self):
        def refs(path):
            return subprocess.check_output(["git", "-C", path, "show-ref"])
        self.assertEqual(refs(self.repo), refs(self.make("repeat", 347)))
        self.assertNotEqual(refs(self.repo), refs(self.make("other", 348)))
        self.assertEqual(len(self.doc["commits"]), 100)
        self.assertTrue(validate(self.doc)["valid"])
        self.assertIn("crossingEdgePairs", audit(self.doc))

    def test_corruption(self):
        for kind, rule in [("width", "stroke-role"), ("handle", "bend-control-handles"),
                           ("protected", "long-lived-exemptions"), ("row", "row-zero")]:
            with self.subTest(kind=kind):
                d = copy.deepcopy(self.doc)
                span = next(s for l in d["lines"] for s in l["spans"])
                if kind == "width":
                    span["width"] = 27
                elif kind == "handle":
                    span["cubics"][0][1][1] += 0.37
                elif kind == "protected":
                    d["protected"] = []
                else:
                    d["rows"][0] += 1
                self.assertIn(rule, [e["rule"] for e in validate(d)["errors"]])

    def test_bad_node_index(self):
        d = copy.deepcopy(self.doc)
        d["lines"][0]["nodes"][0] = -1
        with self.assertRaises(ValueError):
            validate(d)


if __name__ == "__main__":
    unittest.main()
