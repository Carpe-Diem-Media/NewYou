"""Stream the OFF JSONL export into discovery rows. No formula or nutrition approval."""
import argparse
import json
import sys


def clean(value):
    return " ".join(str(value or "").replace("\0", " ").split())[:300]


def products(lines, release, global_scope=False, decode=json.loads):
    for number, line in enumerate(lines, 1):
        # The local export uses literal ASCII country tags. Recheck parsed membership.
        if not global_scope and b"en:south-africa" not in line:
            continue
        item = decode(line)
        za = "en:south-africa" in (item.get("countries_tags") or [])
        if za or global_scope:
            yield {
                "source": "off", "release": release, "native_id": str(number),
                "name": clean(item.get("product_name")), "brand": clean(item.get("brands")),
                "barcode": str(item.get("code") or "").strip(), "za": za,
            }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("release", help="SHA-256 of the original gzip archive")
    parser.add_argument("--global-scope", action="store_true", help="include non-ZA rows")
    args = parser.parse_args()
    for row in products(sys.stdin.buffer, args.release, args.global_scope):
        print(json.dumps(row, ensure_ascii=False))
