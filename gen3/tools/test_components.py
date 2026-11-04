#!/usr/bin/env python3
import json
import unittest
from components import REGISTRY, validate, filelist


class ComponentsTest(unittest.TestCase):
    def setUp(self):
        self.registry = json.loads(REGISTRY.read_text())

    def test_all_component_combinations(self):
        for predictor in self.registry['predictor']:
            for lsq in self.registry['lsq']:
                text = filelist(self.registry, predictor, lsq)
                self.assertIn('+define+ORYUKDO_GEN3_PREDICTOR=', text)
                sources = [p for p in text.splitlines() if not p.startswith('+')]
                self.assertEqual(len(sources), len(set(sources)))

    def test_reject_old_lsq_abi(self):
        self.registry['lsq']['builtin']['abi'] = 1
        with self.assertRaises(ValueError):
            filelist(self.registry)

    def test_reject_invalid_registration(self):
        good = self.registry['lsq']['builtin']
        for patch in ({'abi': 99}, {'module': 'bad;module'}, {'module': 'not_a_module'},
                      {'sources': []}, {'sources': ['../gen2/src/RTL/load_store_queue.sv']},
                      {'sources': ['missing.sv']}):
            with self.subTest(patch=patch), self.assertRaises(ValueError):
                validate(good | patch)


if __name__ == '__main__':
    unittest.main()
