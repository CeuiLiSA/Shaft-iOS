"""Sync 7-language drawer & detail transition strings from Pixiv-Shaft Android XML."""
import json
from pathlib import Path
from xml.etree import ElementTree

root = Path(__file__).resolve().parents[1]
res = root.parent / "Pixiv-Shaft/app/src/main/res"

locales = {
    "zh-Hans": "",
    "zh-Hant": "-zh-rTW",
    "en": "-en",
    "ja": "-ja",
    "ko": "-ko",
    "ru": "-ru",
    "tr": "-tr",
}

def read_xml_map(path: Path) -> dict[str, str]:
    out = {}
    if not path.exists():
        return out
    for entry in ElementTree.parse(path).findall("string"):
        name = entry.get("name")
        if not name:
            continue
        value = "".join(entry.itertext()).replace(r"\n", "\n").replace(r"\'", "'").replace(r'\"', '"')
        out[name] = value
    return out

extra_drawer_keys = [
    "me_section_quick",
    "drawer_section_mine",
    "drawer_section_usage",
    "drawer_section_records",
    "the_others",
    "experimental_section",
    "drawer_section_contact_developer",
    "drawer_developer_feedback",
    "secure_dns_move_up",
    "secure_dns_move_down",
    "viewer_dismiss_reset",
    "download_path_btn_reset",
    "novel_header_reset",
]

transition_keys = [
    "detail_page_transform_title",
    "detail_page_transform_menu",
    "detail_page_transform_hint",
    "detail_page_transform_help_desc",
    "detail_page_transform_melt",
    "detail_page_transform_melt_desc",
    "detail_page_transform_prism",
    "detail_page_transform_prism_desc",
    "detail_page_transform_ripple",
    "detail_page_transform_ripple_desc",
    "detail_page_transform_page_curl",
    "detail_page_transform_page_curl_desc",
    "detail_page_transform_luma_bloom",
    "detail_page_transform_luma_bloom_desc",
    "detail_page_transform_none",
    "detail_page_transform_none_desc",
]

drawer_catalog = {}
transition_catalog = {}

for tag, suffix in locales.items():
    vdir = res / ("values" + suffix)
    main_map = read_xml_map(vdir / "strings.xml")
    drawer_map = read_xml_map(vdir / "strings_drawer.xml")
    for k in extra_drawer_keys:
        if k in main_map and k not in drawer_map:
            drawer_map[k] = main_map[k]
    # Normalize a reliable reset key
    reset_val = (
        main_map.get("viewer_dismiss_reset")
        or main_map.get("download_path_btn_reset")
        or main_map.get("novel_header_reset")
    )
    if reset_val:
        drawer_map["drawer_reset_default"] = reset_val
    for helper_key in ("viewer_dismiss_reset", "download_path_btn_reset", "novel_header_reset"):
        drawer_map.pop(helper_key, None)
    drawer_catalog[tag] = drawer_map

    ios_hints = {
        "zh-Hans": "由 GPU Metal 着色器实时渲染，静止看图零额外开销；开启「减少动态效果」时自动切换为平滑融解。",
        "zh-Hant": "由 GPU Metal 著色器即時渲染，靜止看圖零額外開銷；開啟「減少動態效果」時自動切換為平滑融解。",
        "en": "Rendered in real time by GPU Metal shaders with zero idle overhead. Falls back to a smooth crossfade when Reduce Motion is enabled.",
        "ja": "GPU Metalシェーダーでリアルタイム描画され、静止時の負荷はゼロです。「視差効果を減らす」が有効な場合は滑らかなクロスフェードに切り替わります。",
        "ko": "GPU Metal 셰이더로 실시간 렌더링되며 정지 시 추가 부하가 없습니다. '동작 줄이기'가 켜져 있으면 부드러운 크로스페이드로 전환됩니다.",
        "ru": "Рендерится GPU Metal-шейдерами в реальном времени без нагрузки в покое. При включённом «Уменьшении движения» используется плавное затухание.",
        "tr": "GPU Metal gölgelendiricileriyle gerçek zamanlı olarak işlenir ve durağan halde ek yük oluşturmaz. Hareketi Azalt etkinleştirildiğinde yumuşak çapraz geçişe döner.",
    }

    t_map = {}
    for k in transition_keys:
        if k in main_map:
            val = ios_hints[tag] if k == "detail_page_transform_hint" else main_map[k]
            t_map[k] = val
    transition_catalog[tag] = t_map

drawer_dest = root / "Shaft-iOS/More/drawer-strings.json"
drawer_dest.write_text(json.dumps(drawer_catalog, ensure_ascii=False, indent=2) + "\n")

transition_dest = root / "Shaft-iOS/Detail/detail-transition-strings.json"
transition_dest.write_text(json.dumps(transition_catalog, ensure_ascii=False, indent=2) + "\n")

print("=== drawer-strings.json ===")
for tag, items in drawer_catalog.items():
    print(f"  {tag}: {len(items)} keys")
print("=== detail-transition-strings.json ===")
for tag, items in transition_catalog.items():
    print(f"  {tag}: {len(items)} keys")
