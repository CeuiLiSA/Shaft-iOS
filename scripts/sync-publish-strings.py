"""Sync all 7-language strings_publish_illust.xml resources from Pixiv-Shaft."""
import json
from pathlib import Path
from xml.etree import ElementTree

root = Path(__file__).resolve().parents[1]
res = root.parent / "Pixiv-Shaft/app/src/main/res"
dest = root / "Shaft-iOS/Publish/publish-strings.json"
dest.parent.mkdir(parents=True, exist_ok=True)

locales = {
    "zh-Hans": "",
    "zh-Hant": "-zh-rTW",
    "en": "-en",
    "ja": "-ja",
    "ko": "-ko",
    "ru": "-ru",
    "tr": "-tr",
}

catalog = {}
for tag, suffix in locales.items():
    xml = res / ("values" + suffix) / "strings_publish_illust.xml"
    strings = {}
    if xml.exists():
        for entry in ElementTree.parse(xml).findall("string"):
            name = entry.get("name")
            if not name:
                continue
            value = "".join(entry.itertext()).replace(r"\n", "\n").replace(r"\'", "'").replace(r'\"', '"')
            strings[name] = value
    catalog[tag] = strings

dest.write_text(json.dumps(catalog, ensure_ascii=False, indent=2) + "\n")
for tag, items in catalog.items():
    print(f"{tag}: {len(items)} keys")
