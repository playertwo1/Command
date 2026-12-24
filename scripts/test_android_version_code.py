"""Testes de scripts/android_version_code.py. Uso: python scripts/test_android_version_code.py"""

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from android_version_code import LAST_LEGACY_CODE, version_code


class VersionCodeTests(unittest.TestCase):
    def test_formula(self):
        self.assertEqual(version_code("1.16.0"), 1_016_000)
        self.assertEqual(version_code("1.15.1"), 1_015_001)
        self.assertEqual(version_code("2.0.0"), 2_000_000)

    def test_supera_ultimo_codigo_publicado(self):
        self.assertGreater(version_code("1.15.0"), LAST_LEGACY_CODE)

    def test_cresce_com_a_versao(self):
        ordered = [
            "1.15.0",
            "1.15.1",
            "1.15.999",
            "1.16.0",
            "1.999.999",
            "2.0.0",
            "10.0.0",
        ]
        codes = [version_code(v) for v in ordered]
        self.assertEqual(codes, sorted(codes))
        self.assertEqual(len(set(codes)), len(codes))

    def test_recusa_entrada_invalida(self):
        for bad in [
            "",
            "0.0.0",
            "1.15",
            "1.15.0-beta.1",
            "v1.15.0",
            "1.1000.0",
            "1.0.1000",
            "01.2.3",
        ]:
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                version_code(bad)

    def test_recusa_acima_do_limite_android(self):
        with self.assertRaises(ValueError):
            version_code("2101.0.0")


if __name__ == "__main__":
    unittest.main()
