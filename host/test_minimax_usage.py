#!/usr/bin/env python3
"""Unit tests for the MiniMax quota fetcher and config."""

from __future__ import annotations

import json
import os
import tempfile
import unittest
import urllib.error
from pathlib import Path
from unittest.mock import patch

import app_config
import cache_util
import detect_sources
import minimax_usage


class MiniMaxMapTests(unittest.TestCase):
    def test_inverts_remaining_usage_counts_in_model_remains(self):
        now = 1773907200  # 2026-03-19 08:00:00Z approx
        body = {
            "base_resp": {"status_code": 0, "status_msg": "success"},
            "model_remains": [
                {
                    "model_name": "speech-02-hd",
                    "current_interval_total_count": 500,
                    "current_interval_usage_count": 500,
                    "start_time": (now - 3600) * 1000,
                    "end_time": (now + 14400) * 1000,
                },
                {
                    "model_name": "MiniMax-M3",
                    "plan_name": "Go",
                    "start_time": (now - 3600) * 1000,
                    "end_time": (now + 14400) * 1000,
                    "remains_time": 14400000,
                    "current_interval_total_count": 1500,
                    "current_interval_usage_count": 1407,
                    "current_weekly_total_count": 52500,
                    "current_weekly_usage_count": 51586,
                    "weekly_start_time": (now - 86400) * 1000,
                    "weekly_end_time": (now + 6 * 86400) * 1000,
                    "weekly_remains_time": 6 * 86400 * 1000,
                },
            ],
        }
        out = minimax_usage._map(body, now=now)
        self.assertTrue(out["ok"])
        self.assertEqual(out["plan"], "Go")
        # 1500 - 1407 = 93 used -> 93 / 1500 = 6.2%
        self.assertEqual(out["session"]["pct"], 6.2)
        self.assertEqual(out["session"]["resets_in_s"], 14400)
        self.assertEqual(out["session"]["window_s"], 18000)
        # 52500 - 51586 = 914 used -> 914 / 52500 = 1.74% -> 1.7%
        self.assertEqual(out["week"]["pct"], 1.7)
        self.assertEqual(out["week"]["resets_in_s"], 6 * 86400)
        self.assertEqual(out["week"]["window_s"], 7 * 86400)

    def test_maps_data_dict_shape_and_remains_time_fallback(self):
        now = 1773907200
        body = {
            "base_resp": {"status_code": 0},
            "data": {
                "plan_name": "Explore",
                "remains_time": 7196264,
                "weekly_remains_time": 316796264,
                "current_interval_total_count": 1500,
                "current_interval_usage_count": 1407,
                "current_weekly_total_count": 52500,
                "current_weekly_usage_count": 51586,
                "model_name": "MiniMax-M3",
            },
        }
        out = minimax_usage._map(body, now=now)
        self.assertTrue(out["ok"])
        self.assertEqual(out["plan"], "Explore")
        self.assertEqual(out["session"]["pct"], 6.2)
        self.assertEqual(out["session"]["resets_in_s"], 7196)
        self.assertEqual(out["session"]["window_s"], minimax_usage.SESSION_WINDOW_S)
        self.assertEqual(out["week"]["pct"], 1.7)
        self.assertEqual(out["week"]["resets_in_s"], 316796)
        self.assertEqual(out["week"]["window_s"], minimax_usage.WEEK_WINDOW_S)

    def test_maps_scale_tier_weekly_only(self):
        now = 1773907200
        body = {
            "base_resp": {"status_code": 0},
            "model_remains": [
                {
                    "model_name": "MiniMax-M4",
                    "tier": "Scale",
                    "current_weekly_total_count": 100000,
                    "current_weekly_usage_count": 75000,
                    "weekly_end_time": (now + 3600) * 1000,
                }
            ],
        }
        out = minimax_usage._map(body, now=now)
        self.assertTrue(out["ok"])
        self.assertEqual(out["plan"], "Scale")
        self.assertIsNone(out["session"])
        self.assertEqual(out["week"]["pct"], 25.0)
        self.assertEqual(out["week"]["resets_in_s"], 3600)

    def test_base_resp_2062_raises_no_plan(self):
        with self.assertRaises(minimax_usage.NoPlanError):
            minimax_usage._map({"base_resp": {"status_code": 2062, "status_msg": "no plan"}})

    def test_base_resp_1004_raises_auth_error(self):
        with self.assertRaises(minimax_usage.AuthError):
            minimax_usage._map({
                "base_resp": {"status_code": 1004, "status_msg": "cookie is missing"}
            })


class MiniMaxFetchAndConfigTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.cfg_path = str(Path(self.tmp.name) / "config.json")
        self.cache_dir = str(Path(self.tmp.name) / "cache")
        self.cfg_patch = patch.object(app_config, "STORE_PATH", self.cfg_path)
        self.cache_patch = patch.object(cache_util, "CACHE_DIR", self.cache_dir)
        self.cfg_patch.start()
        self.cache_patch.start()
        app_config.reload()
        minimax_usage._cache.update(t=0.0, data=None, err=None, fail_streak=0, rl_strikes=0, retry_at=0.0)

    def tearDown(self):
        self.cfg_patch.stop()
        self.cache_patch.stop()
        app_config.reload()
        self.tmp.cleanup()
        minimax_usage._cache.update(t=0.0, data=None, err=None, fail_streak=0, rl_strikes=0, retry_at=0.0)

    def test_region_config_roundtrip_and_validation(self):
        self.assertEqual(app_config.minimax_region(), "global")
        self.assertEqual(app_config.set_minimax_region("CN"), "cn")
        self.assertEqual(app_config.minimax_region(), "cn")
        with self.assertRaises(ValueError):
            app_config.set_minimax_region("eu")

    def test_credential_precedence_and_detect_probe(self):
        mmx_dir = Path(self.tmp.name) / "mmx"
        mmx_dir.mkdir()
        (mmx_dir / "config.json").write_text(json.dumps({
            "api_key": "cli-key",
            "region": "cn",
        }))
        with patch.dict(os.environ, {"MMX_CONFIG_DIR": str(mmx_dir)}, clear=False):
            os.environ.pop("MINIMAX_API_KEY", None)
            os.environ.pop("HEADROOM_MINIMAX_TOKEN", None)
            with patch.object(minimax_usage, "_keychain_token", return_value=None):
                self.assertEqual(minimax_usage._token(allow_ui=False), "cli-key")
                self.assertEqual(minimax_usage._region(), "cn")
            with patch.object(minimax_usage, "_keychain_token", return_value="kc-key"):
                self.assertEqual(minimax_usage._token(allow_ui=False), "kc-key")
            with patch.dict(os.environ, {"HEADROOM_MINIMAX_TOKEN": "hr-env"}, clear=False):
                with patch.object(minimax_usage, "_keychain_token", return_value="kc-key"):
                    self.assertEqual(minimax_usage._token(allow_ui=False), "hr-env")
            with patch.dict(os.environ, {"MINIMAX_API_KEY": "mm-env", "HEADROOM_MINIMAX_TOKEN": "hr-env"}, clear=False):
                self.assertEqual(minimax_usage._token(allow_ui=False), "mm-env")

        with patch.dict(os.environ, {"MMX_CONFIG_DIR": str(mmx_dir)}, clear=False):
            os.environ.pop("MINIMAX_API_KEY", None)
            os.environ.pop("HEADROOM_MINIMAX_TOKEN", None)
            with patch.object(detect_sources, "_headroom_token", return_value=False):
                self.assertTrue(detect_sources.minimax_signed_in())

    def test_fallback_from_token_plan_to_coding_plan_and_cn_urls(self):
        seen_urls = []

        def fake_request(url, token, timeout=15):
            seen_urls.append(url)
            if url.endswith("/v1/token_plan/remains"):
                raise urllib.error.HTTPError(url, 404, "Not Found", {}, None)
            return {
                "base_resp": {"status_code": 0},
                "model_remains": [{
                    "model_name": "MiniMax-M3",
                    "current_interval_total_count": 100,
                    "current_interval_usage_count": 80,
                    "remains_time": 60000,
                }],
            }

        app_config.set_minimax_region("cn")
        with patch.dict(os.environ, {"MINIMAX_API_KEY": "sk-cp-test"}, clear=False):
            with patch.object(minimax_usage, "_request", side_effect=fake_request):
                out = minimax_usage.fetch_quota(force=True)

        self.assertTrue(out["ok"])
        self.assertEqual(out["session"]["pct"], 20.0)
        self.assertEqual(
            seen_urls,
            [
                "https://www.minimaxi.com/v1/token_plan/remains",
                "https://api.minimaxi.com/v1/api/openplatform/coding_plan/remains",
            ],
        )

    def test_2062_stops_without_fallback_and_preserves_stale(self):
        seen_urls = []

        def good_request(url, token, timeout=15):
            return {
                "base_resp": {"status_code": 0},
                "data": {
                    "current_interval_total_count": 100,
                    "current_interval_usage_count": 50,
                    "remains_time": 120000,
                },
            }

        def no_plan_request(url, token, timeout=15):
            seen_urls.append(url)
            return {"base_resp": {"status_code": 2062, "status_msg": "no plan"}}

        with patch.dict(os.environ, {"MINIMAX_API_KEY": "sk-cp-test"}, clear=False):
            with patch.object(minimax_usage, "_request", side_effect=good_request):
                first = minimax_usage.fetch_quota(force=True)
            self.assertTrue(first["ok"])
            with patch.object(minimax_usage, "_request", side_effect=no_plan_request):
                second = minimax_usage.fetch_quota(force=True)

        self.assertEqual(len(seen_urls), 1)
        self.assertTrue(second["ok"])
        self.assertTrue(second["stale"])
        self.assertIn("Token Plan", second["error"])

    def test_1004_marks_auth_required_after_fallback(self):
        def cookie_err(url, token, timeout=15):
            return {"base_resp": {"status_code": 1004, "status_msg": "cookie is missing"}}

        with patch.dict(os.environ, {"MINIMAX_API_KEY": "sk-cp-test"}, clear=False):
            with patch.object(minimax_usage, "_request", side_effect=cookie_err):
                out = minimax_usage.fetch_quota(force=True)

        self.assertFalse(out["ok"])
        self.assertTrue(out["auth_required"])
        self.assertIn("cookie", out["error"])

    def test_minimax_base_url_override(self):
        with patch.dict(os.environ, {"MINIMAX_BASE_URL": "https://proxy.example.com/"}, clear=False):
            self.assertEqual(
                minimax_usage._candidate_urls(),
                (
                    "https://proxy.example.com/v1/token_plan/remains",
                    "https://proxy.example.com/v1/api/openplatform/coding_plan/remains",
                ),
            )


if __name__ == "__main__":
    unittest.main()
