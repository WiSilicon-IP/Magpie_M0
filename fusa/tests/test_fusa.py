# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 WiSilicon. All rights reserved.
"""fusa/ 的單元測試：python3.12 -m unittest discover -s fusa/tests"""
import copy
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

import yaml

FUSA = Path(__file__).resolve().parents[1]
ROOT = FUSA.parent
sys.path.insert(0, str(FUSA))
import hsr_check  # noqa: E402
import metrics  # noqa: E402


class TestMetrics(unittest.TestCase):
    def test_iso_targets(self):
        self.assertIsNone(metrics.ISO_TARGETS['A'])
        self.assertIsNone(metrics.ISO_TARGETS['QM'])
        self.assertEqual(metrics.ISO_TARGETS['B'], {'spfm': 0.90, 'lfm': 0.60, 'pmhf_fit': 100.0})
        self.assertEqual(metrics.ISO_TARGETS['C'], {'spfm': 0.97, 'lfm': 0.80, 'pmhf_fit': 100.0})
        self.assertEqual(metrics.ISO_TARGETS['D'], {'spfm': 0.99, 'lfm': 0.90, 'pmhf_fit': 10.0})

    def test_classify(self):
        c = metrics.classify
        self.assertEqual(c('function', 'detected')[0], 'MPF_D')
        self.assertEqual(c('function', 'masked')[0], 'S')
        self.assertEqual(c('function', 'silent')[0], 'RF')
        self.assertEqual(c('function', 'latent')[0], 'RF')          # 保守
        self.assertEqual(c('function', 'silent', covered=False)[0], 'SPF')
        self.assertEqual(c('safety_mechanism', 'latent')[0], 'MPF_L')
        self.assertEqual(c('safety_mechanism', 'recovered')[0], 'MPF_D')
        self.assertEqual(c('safety_mechanism', 'masked')[0], 'S')
        with self.assertRaises(ValueError):
            c('function', 'error')

    def test_cp_upper(self):
        # k=0 時有解析解：1 − (1−conf)^(1/n)
        self.assertAlmostEqual(metrics.cp_upper(0, 30), 1 - 0.05 ** (1 / 30), places=6)
        self.assertEqual(metrics.cp_upper(5, 5), 1.0)
        self.assertEqual(metrics.cp_upper(0, 0), 1.0)
        a, b = metrics.cp_upper(5, 100), metrics.cp_upper(5, 1000)
        self.assertGreater(a, 0.05)
        self.assertGreater(b, 0.005)
        self.assertLess(b, a)

    def test_metrics_hand_computed(self):
        parts = [dict(name='main', role='function', bits=100, counts={'S': 50, 'MPF_D': 45, 'RF': 5}),
                 dict(name='shadow', role='safety_mechanism', bits=100, counts={'S': 60, 'MPF_D': 30, 'MPF_L': 10}),
                 dict(name='debug', role='function', bits=50, safety_related=False, counts={'S': 1})]
        r = metrics.metrics(parts)
        self.assertAlmostEqual(r['lambda_total'], 200)
        self.assertAlmostEqual(r['spfm'], 1 - 5 / 200)                 # 0.975
        self.assertAlmostEqual(r['lfm'], 1 - 10 / 195)                 # 0.9487
        self.assertLess(r['spfm_lower'], r['spfm'])
        self.assertLess(r['lfm_lower'], r['lfm'])
        self.assertIsNone(r['pmhf_fit'])
        self.assertAlmostEqual(r['partitions'][0]['dc'], 45 / 50)
        r2 = metrics.metrics(parts, fit_per_bit=0.01)
        self.assertAlmostEqual(r2['pmhf_fit'], 0.05)                   # λ_RF = 100 × 0.01 × 5%
        self.assertAlmostEqual(r2['spfm'], r['spfm'])                   # 比例與絕對 FIT 無關

    def test_judge(self):
        ok = dict(spfm_lower=0.95, lfm_lower=0.7, pmhf_fit=None)
        self.assertEqual(metrics.judge(ok, 'B')['status'], 'PASS')
        self.assertEqual(metrics.judge(ok, 'C')['status'], 'FAIL')
        self.assertEqual(metrics.judge(ok, 'A')['status'], 'NOT_APPLICABLE')
        self.assertEqual(metrics.judge(dict(ok, pmhf_fit=150), 'B')['status'], 'FAIL')


class TestHsrCheck(unittest.TestCase):
    CASES = {'baseline', 'cmp_a_b0', 'cmp_a_b93', 'cmp_a_b186', 'cmp_b_b0', 'cmp_b_b93', 'cmp_b_b186',
             'core_pc_b3', 'selftest', 'rst_a', 'rst_b', 'rst_ab', 'single_core'}

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(dir=str(FUSA / 'tests')))
        (self.tmp / 'fusa').mkdir()
        for f in ('hsr.yaml', 'dfmea.yaml', 'aou.yaml'):
            shutil.copy(FUSA / f, self.tmp / 'fusa' / f)
        shutil.copytree(ROOT / 'rtl', self.tmp / 'rtl')
        shutil.copytree(ROOT / 'soc/rtl', self.tmp / 'soc/rtl')
        shutil.copytree(ROOT / 'ip', self.tmp / 'ip')

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def edit(self, name, fn):
        p = self.tmp / 'fusa' / name
        d = yaml.safe_load(p.read_text())
        fn(d)
        p.write_text(yaml.safe_dump(d, allow_unicode=True, sort_keys=False))

    def errors(self):
        return {(r, w) for r, s, w, _ in hsr_check.check(self.tmp, self.CASES) if s == 'ERROR'}

    def test_repo_clean(self):
        res = hsr_check.check(ROOT)
        self.assertEqual([x for x in res if x[1] == 'ERROR'], [])

    def req(self, d, rid):
        return next(r for r in d['requirements'] if r['id'] == rid)

    def test_asil_mismatch(self):
        self.edit('hsr.yaml', lambda d: self.req(d, 'HSR-M0-DCLS-01').update(asil='D'))
        self.assertIn(('HC-03', 'HSR-M0-DCLS-01'), self.errors())

    def test_qm_without_goal(self):
        self.edit('hsr.yaml', lambda d: self.req(d, 'HSR-M0-DCLS-06').update(asil='B'))
        self.assertIn(('HC-03', 'HSR-M0-DCLS-06'), self.errors())

    def test_unknown_module(self):
        self.edit('hsr.yaml', lambda d: self.req(d, 'HSR-M0-DCLS-02').update(block='dcls_cmp / no_such_block'))
        self.assertIn(('HC-04', 'HSR-M0-DCLS-02'), self.errors())

    def test_metric_target(self):
        self.edit('hsr.yaml', lambda d: self.req(d, 'HSR-M0-DCLS-07').update(target='pmhf_max_fit'))
        self.assertIn(('HC-05', 'HSR-M0-DCLS-07'), self.errors())

    def test_mechanism_needs_fi(self):
        self.edit('hsr.yaml', lambda d: self.req(d, 'HSR-M0-DCLS-04').update(methods=['requirements_test']))
        self.assertIn(('HC-06', 'HSR-M0-DCLS-04'), self.errors())

    def test_implemented_needs_cases(self):
        self.edit('hsr.yaml', lambda d: self.req(d, 'HSR-M0-DCLS-03').update(verify=[]))
        self.assertIn(('HC-07', 'HSR-M0-DCLS-03'), self.errors())

    def test_unknown_case(self):
        self.edit('hsr.yaml', lambda d: self.req(d, 'HSR-M0-DCLS-05').update(verify=['nope']))
        self.assertIn(('HC-08', 'HSR-M0-DCLS-05'), self.errors())

    def test_orphan_requirement(self):
        self.edit('dfmea.yaml', lambda d: d['rows'].__setitem__(
            1, dict(d['rows'][1], hsr=[], aou=['AOU-M0-2'])))
        self.assertIn(('HC-09', 'HSR-M0-DCLS-03'), self.errors())

    def test_dfmea_without_trace(self):
        self.edit('dfmea.yaml', lambda d: d['rows'][5].update(aou=[]))
        self.assertIn(('HC-09', 'DFMEA-M0-DCLS-006'), self.errors())

    def test_aou_related(self):
        self.edit('aou.yaml', lambda d: d['aou'][0].update(related=['HSR-X-99']))
        self.assertIn(('HC-10', 'AOU-M0-1'), self.errors())

    def test_target_below_iso(self):
        self.edit('hsr.yaml', lambda d: d['assumed_target'].update(spfm_min=0.85))
        self.assertIn(('HC-12', 'assumed_target'), self.errors())


if __name__ == '__main__':
    unittest.main()
