import json
import unittest
from collections import Counter
from pathlib import Path
from tempfile import TemporaryDirectory

import extract_usda as usda


class ExtractionTest(unittest.TestCase):
    def test_unreviewed_archive_rejected(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "changed.zip"
            path.write_bytes(b"unknown release")
            with self.assertRaisesRegex(ValueError, "digest"):
                usda.project(path, "sr_legacy")

    @unittest.skipUnless(
        all((usda.DEFAULT / f"FoodData_Central_{stem}.zip").is_file()
            for stem, _ in usda.RELEASES.values()), "requires local USDA CSV archives"
    )
    def test_release_projection(self):
        rows = usda.extract(usda.DEFAULT)
        self.assertEqual(Counter(r["source"] for r in rows),
                         {"sr_legacy": 7793, "foundation": 395, "fndds": 5432})
        foods = {r["native_id"]: r for r in rows}
        self.assertEqual(len(foods), 13620)
        self.assertEqual(foods["2705384"]["nutrients"],
                         dict(kcal="52", kj=None, protein="3.33", carbs="4.83", fat="2.14"))
        self.assertEqual(foods["2705383"]["measures"][0], dict(label="1 cup", grams="246.0"))
        self.assertEqual(foods["2727566"]["nutrients"]["carbs"], "-0.47505")
        self.assertEqual(foods["321358"]["measures"][0], dict(label="2.0 tablespoon", grams="33.9"))
        self.assertEqual(foods["171705"]["nutrients"]["carbs"], "8.53")
        self.assertEqual(foods["171077"]["nutrients"]["carbs"], "0")
        menu = [r for r in rows if r["ingredient"]]
        self.assertEqual(len(menu), 12)
        self.assertEqual({r["source"] for r in menu}, {"sr_legacy"})
        self.assertEqual(menu, json.loads(Path(__file__).with_name("usda_menu.json").read_text()))
