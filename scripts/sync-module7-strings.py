#!/usr/bin/env python3
"""Sync Module 7 localized strings (7 languages) from Pixiv-Shaft Android XML."""

from __future__ import annotations

import json
import os
import re
import xml.etree.ElementTree as ET
from pathlib import Path

ANDROID_RES = Path("/Users/ceuilisa/Desktop/code/Pixiv-Shaft/app/src/main/res")
OUT_PATH = Path("/Users/ceuilisa/Desktop/code/Shaft-iOS/Shaft-iOS/Localization/module7-strings.json")

LOCALES = {
    "zh-Hans": "values",
    "zh-Hant": "values-zh-rTW",
    "en": "values-en",
    "ja": "values-ja",
    "ko": "values-ko",
    "ru": "values-ru",
    "tr": "values-tr",
}

KEYS = [
    # Part A: Web login & Account management
    "street_web_login_toolbar",
    "street_web_login_success",
    "street_csrf_failed",
    "web_login_redirect_loop_title",
    "web_login_redirect_loop_message",
    "web_login_redirect_loop_clear",
    "web_login_account_mismatch_title",
    "web_login_account_mismatch_message",
    "web_login_account_mismatch_cancel",
    "web_login_account_mismatch_relogin",
    "web_login_verify_unavailable_title",
    "web_login_verify_unavailable_message",
    "web_login_verify_unavailable_reject",
    "web_login_verify_unavailable_force",
    "web_login_ready_verifying",
    "web_login_ready_finishing",
    "web_login_ready_message",
    "web_login_ready_collapse",
    "web_login_ready_return",
    "web_login_ready_expand",
    "account_switch_web_not_logged_in",
    "account_switch_web_checking",
    "account_switch_web_expired",
    "account_switch_web_logged_in",
    "account_switch_web_check_failed",
    "account_switch_web_clear_title",
    "account_switch_web_clear_confirm",
    "account_switch_web_clear_action",
    "account_switch_web_cleared",
    "debug_web_login_expired_title",
    "debug_web_login_expired_desc",
    "debug_web_login_expired_toast",
    # Part B: Cloud history sync notice & email recovery
    "history_cloud_retry",
    "history_cloud_what_happened",
    "history_cloud_retry_details",
    "history_cloud_permission_required",
    "history_cloud_permission_details",
    "history_cloud_retry_action",
    "history_device_access",
    "history_device_restore_by_email",
    "history_device_close",
    # Part C: 7 UX polish items
    "bottom_bar_hide_labels",
    "bottom_bar_hide_labels_desc",
    "comments_disabled_by_author",
    "comments_disabled_short",
    "v3_search_title",
    "v3_title_search_series_manga",
    "v3_title_search_full_manga",
    "v3_title_search_manga",
    "v3_title_search_all_artworks",
    "v3_title_search_series_all",
    "v3_title_search_full_all",
    "v3_title_search_exact",
    "v3_title_search_open_series",
    "v3_title_copy",
    "setting_max_concurrent_downloads",
    "setting_max_concurrent_downloads_one",
    "setting_max_concurrent_downloads_n",
    "setting_max_concurrent_downloads_changed",
    "setting_max_concurrent_downloads_tier_title",
    "setting_max_concurrent_downloads_tier_msg_pro",
    "setting_max_concurrent_downloads_tier_msg_max",
    "setting_max_concurrent_downloads_tier_msg_max_from_pro",
    "setting_max_concurrent_downloads_tier_cta",
    "setting_haptic_item_like",
    "setting_haptic_item_like_desc",
    "illust_badge_downloaded",
    "illust_badge_partially_downloaded",
]

# Platform-accurate debug copy for iOS (matches Android's translatable="false" debug strings)
IOS_DEBUG_OVERRIDES = {
    "debug_web_login_expired_desc": "仅将 App 内 Web 登录状态标为失效并清持久化状态，不动内置浏览器 Cookie，用于测试防无限重定向",
}


def unescape_android(text: str) -> str:
    text = text.strip()
    if len(text) >= 2 and text[0] == '"' and text[-1] == '"':
        text = text[1:-1]
    text = text.replace("\\n", "\n").replace("\\t", "\t").replace("\\'", "'").replace('\\"', '"')
    # Convert Android %1$s / %1$d / %2$s to Swift-compatible positional format specifiers
    text = re.sub(r"%(\d+)\$s", r"%\1$@", text)
    text = re.sub(r"%s", "%@", text)
    return text


def load_xml_strings(values_dir: Path) -> dict[str, str]:
    result: dict[str, str] = {}
    for xml_file in sorted(values_dir.glob("strings*.xml")):
        tree = ET.parse(xml_file)
        root = tree.getroot()
        for elem in root.findall("string"):
            name = elem.attrib.get("name")
            if not name:
                continue
            raw = "".join(elem.itertext())
            result[name] = unescape_android(raw)
    return result


def main() -> None:
    zh_hans = load_xml_strings(ANDROID_RES / LOCALES["zh-Hans"])
    en_base = load_xml_strings(ANDROID_RES / LOCALES["en"])
    catalog: dict[str, dict[str, str]] = {}

    for locale, folder in LOCALES.items():
        strings = load_xml_strings(ANDROID_RES / folder)
        bundle: dict[str, str] = {}
        for key in KEYS:
            if key in IOS_DEBUG_OVERRIDES and locale in ("zh-Hans", "zh-Hant"):
                bundle[key] = IOS_DEBUG_OVERRIDES[key]
            elif key in strings:
                bundle[key] = strings[key]
            elif key in en_base:
                bundle[key] = en_base[key]
            elif key in zh_hans:
                bundle[key] = zh_hans[key]
            else:
                raise SystemExit(f"Missing key {key!r} in all Android string catalogs!")
        catalog[locale] = bundle

    OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    OUT_PATH.write_text(json.dumps(catalog, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote {len(KEYS)} keys x {len(LOCALES)} locales to {OUT_PATH}")


if __name__ == "__main__":
    main()
