"""Refresh the vault, rankings and artlist UI strings from the Android checkout."""
import json
import re
from pathlib import Path
from xml.etree import ElementTree

root = Path(__file__).resolve().parents[1]
res = root.parent / "Pixiv-Shaft/app/src/main/res"
dest = root / "Shaft-iOS/Discover"
locales = {"zh-Hans": "", "zh-Hant": "-zh-rTW", "en": "-en", "ja": "-ja",
           "ko": "-ko", "ru": "-ru", "tr": "-tr"}
catalog = {}
art = json.loads((dest / "artlist-strings.json").read_text())
for tag, suffix in locales.items():
    strings = catalog[tag] = {}
    for filename in ("strings", "strings_corpus_v3", "strings_discover_rankings", "strings_rank_gate", "strings_artlist", "strings_artist_hub", "strings_constellation", "strings_harvest_discover"):
        xml = res / ("values" + suffix) / (filename + ".xml")
        if not xml.exists():
            continue
        for entry in ElementTree.parse(xml).findall("string"):
            name = entry.get("name")
            if filename == "strings" and not name.startswith(("tag_list_", "tag_rename_", "tag_conflict_", "add_allow_tag_title",
                    "setting_haptic_", "consistent_", "conversion_works", "single_works",
                    "gallery_works", "corpus_library", "corpus_topic_updates_", "search_results_withheld", "drawer_developer", "drawer_section_contact_developer")):
                continue
            value = "".join(entry.itertext()).replace(r"\n", "\n").replace(r"\'", "'").replace(r'\"', '"')
            if filename == "strings_artlist":
                if name not in art[tag]:
                    art[tag][name] = value
            else:
                strings[name] = value
(dest / "artlist-strings.json").write_text(json.dumps(art, ensure_ascii=False, indent=2) + "\n")

# Use the same encrypted local dictionary as Android, without writing plaintext terms.
policy = (res.parent / "java/ceui/pixiv/ui/search/SearchRiskPolicy.kt").read_text()
payload = re.search(r'ENCRYPTED_TERMS = "([^"]+)"', policy)[1]
def mask(name):
    return [int(v) for v in re.findall(r'\d+', re.search(name + r' = intArrayOf\(([^)]+)', policy)[1])]
catalog["policy"] = {"payload": payload, "a": bytes(mask("keyMask")).hex(), "b": bytes(mask("maskedKey")).hex()}
(dest / "discovery-v3.json").write_text(json.dumps(catalog, ensure_ascii=False, indent=2) + "\n")
