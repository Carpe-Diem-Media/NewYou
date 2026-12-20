"""Project pinned USDA CSV releases for the disposable FP-005 catalogue."""
import argparse
import csv
import hashlib
import io
import json
from pathlib import Path
from zipfile import ZipFile

DEFAULT = Path.home() / "Downloads/FAO"
RELEASES = {
    "sr_legacy": ("sr_legacy_food_csv_2018-04", "b80817294b8850530aaedf2e515c02593b1824f763a0ff356e5c2081643e6fd0"),
    "foundation": ("foundation_food_csv_2026-04-30", "70457ee9d9342f43bda2010318c85f04210c689fdeb9cd2da4c513b0e8dbc655"),
    "fndds": ("survey_food_csv_2024-10-31", "5ccc25ec2777a8982fbb61378a42f415316173eb11e48c9a8ba4cb19f5a4f29c"),
}
MENU = {
    "173905": "oats", "171688": "apple", "169757": "rice", "173735": "beans",
    "170093": "potato", "170394": "carrots", "171284": "yogurt", "169118": "pear",
    "171477": "chicken", "172421": "lentils", "171705": "avocado", "171077": "raw_chicken",
}
# Only reported Energy (kcal/kJ), never substitute distinct Atwater methods.
FIELDS = ("kcal", "kj", "protein", "carbs", "fat")
FDC = dict(zip(("1008", "1062", "1003", "1005", "1004"), FIELDS))
FNDDS = dict(zip(("208", "268", "203", "205", "204"), FIELDS))


def project(path, source):
    # Parse the same bytes we verified. Unknown releases require fresh mapping review.
    data = path.read_bytes()
    release = hashlib.sha256(data).hexdigest()
    stem, expected = RELEASES[source]
    if release != expected:
        raise ValueError(f"unexpected archive digest for {source}")

    with ZipFile(io.BytesIO(data)) as archive:
        def rows(table):
            with archive.open(f"FoodData_Central_{stem}/{table}.csv") as stream:
                yield from csv.DictReader(io.TextIOWrapper(stream, encoding="utf-8"))

        ids = {r["fdc_id"] for r in rows("foundation_food")} if source == "foundation" else None
        foods = {}
        for row in rows("food"):
            key = row["fdc_id"]
            if ids is not None and key not in ids:
                continue
            foods[key] = dict(source=source, release=release, native_id=key,
                              name=row["description"], nutrients=dict.fromkeys(FIELDS),
                              measures=[], ingredient=MENU.get(key) if source == "sr_legacy" else None)

        codes = FNDDS if source == "fndds" else FDC
        for row in rows("food_nutrient"):
            food = foods.get(row["fdc_id"])
            field = codes.get(row["nutrient_id"])
            if food and field:
                food["nutrients"][field] = row["amount"] or None

        units = {r["id"]: r["name"] for r in rows("measure_unit")}
        for row in rows("food_portion"):
            food = foods.get(row["fdc_id"])
            if not food or row["gram_weight"] == "0.0":
                continue
            if source == "fndds":
                label = row["portion_description"]
            else:
                unit = units[row["measure_unit_id"]] if source == "foundation" else ""
                parts = (row["amount"], unit, row["modifier"], row["portion_description"])
                label = " ".join(filter(None, parts))
            food["measures"].append(dict(label=label, grams=row["gram_weight"]))
        return list(foods.values())


def extract(directory):
    return [food for source, (stem, _) in RELEASES.items()
            for food in project(directory / f"FoodData_Central_{stem}.zip", source)]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--archives", type=Path, default=DEFAULT)
    parser.add_argument("--menu", type=Path)
    args = parser.parse_args()
    foods = extract(args.archives)
    with args.output.open("w", encoding="utf-8") as output:
        for food in foods:
            print(json.dumps(food, ensure_ascii=False), file=output)
    if args.menu:
        menu = [food for food in foods if food["ingredient"]]
        args.menu.write_text(json.dumps(menu, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
