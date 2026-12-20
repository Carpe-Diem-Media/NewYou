import unittest

from extract_off import products


class ProductTest(unittest.TestCase):
    def test_barcode_is_not_identity_and_global_matches_stay_separate(self):
        rows = [
            b'{"code":"001","product_name":"Milk","countries_tags":["en:south-africa"]}',
            b'{"code":"001","product_name":"Melk","countries_tags":["en:south-africa"]}',
            b'{"code":"002","product_name":"Milk","countries_tags":["en:canada"]}',
            b'{"code":"003","countries_tags":["en:south-africa"]}',
        ]
        local = list(products(rows, "release"))
        self.assertEqual([r["barcode"] for r in local], ["001", "001", "003"])
        self.assertEqual([r["native_id"] for r in local], ["1", "2", "4"])
        self.assertEqual(local[-1]["name"], "")
        self.assertEqual(len(list(products(rows, "release", global_scope=True))), 4)
        self.assertNotIn("nutrients", local[0])
