"""MiniMax Token Plan / Coding Plan quota fetcher for Headroom.

Reads credentials from, in order: MINIMAX_API_KEY / HEADROOM_MINIMAX_TOKEN,
Headroom's macOS Keychain item, or the local MiniMax CLI config
(~/.mmx/config.json via MMX_CONFIG_DIR, or ~/.minimax/config.json).

Queries the official Token Plan remains endpoint first and falls back to the
OpenPlatform Coding Plan remains path for older keys/portals:
- Global (`minimax.io`):
  - `https://www.minimax.io/v1/token_plan/remains`
  - `https://api.minimax.io/v1/api/openplatform/coding_plan/remains`
- China (`minimaxi.com`):
  - `https://www.minimaxi.com/v1/token_plan/remains`
  - `https://api.minimaxi.com/v1/api/openplatform/coding_plan/remains`

Quirk in MiniMax's API: `current_interval_usage_count` and
`current_weekly_usage_count` report the REMAINING allowance rather than the
amount consumed, so used = max(0, total - usage_count).

Tokens are never returned in payloads or logs. Stdlib only.
"""

from __future__ import annotations

import json
import os
import time
import urllib.error

import app_config
import cache_util
import http_util
import keychain
import quota_util

CACHE_TTL_S = 120
FAIL_TTL_S = 30
DISK = "minimax_quota"
KEYCHAIN_SERVICE = "com.centaur-labs.headroom.minimax"
KEYCHAIN_ACCOUNT = "access-token"
SESSION_WINDOW_S = 5 * 3600
WEEK_WINDOW_S = 7 * 86400

REGION_GLOBAL = "global"
REGION_CN = "cn"
VALID_REGIONS = (REGION_GLOBAL, REGION_CN)

ENDPOINTS = {
    REGION_GLOBAL: (
        "https://www.minimax.io/v1/token_plan/remains",
        "https://api.minimax.io/v1/api/openplatform/coding_plan/remains",
    ),
    REGION_CN: (
        "https://www.minimaxi.com/v1/token_plan/remains",
        "https://api.minimaxi.com/v1/api/openplatform/coding_plan/remains",
    ),
}

_MEDIA_KEYWORDS = ("speech", "image", "video", "music", "hailuo", "audio")

_cache = {"t": 0.0, "data": None, "err": None}
_EMPTY = {
    "ok": False,
    "configured": False,
    "error": None,
    "plan": None,
    "session": None,
    "week": None,
}


class NoPlanError(ValueError):
    """Key is valid for pay-as-you-go, not an active Token Plan (code 2062)."""


class AuthError(ValueError):
    """MiniMax rejected the credential or required a portal session."""


def _normalize_region(value):
    if not value:
        return None
    low = str(value).strip().lower()
    if low in ("cn", "china", "minimaxi", "minimaxi.com"):
        return REGION_CN
    if "minimaxi.com" in low:
        return REGION_CN
    if low in ("global", "intl", "international", "overseas", "minimax.io"):
        return REGION_GLOBAL
    return REGION_GLOBAL


def _cli_config_paths():
    mmx_dir = os.environ.get("MMX_CONFIG_DIR") or "~/.mmx"
    return (
        os.path.expanduser(os.path.join(mmx_dir, "config.json")),
        os.path.expanduser("~/.minimax/config.json"),
    )


def _extract_cli_token(blob):
    if not isinstance(blob, dict):
        return None
    for key in ("api_key", "apiKey", "access_token", "accessToken", "token"):
        val = blob.get(key)
        if isinstance(val, str) and val.strip():
            return val.strip()
    for nested_key in ("auth", "oauth"):
        nested = blob.get(nested_key)
        if isinstance(nested, dict):
            for key in ("access_token", "accessToken", "api_key", "apiKey", "token"):
                val = nested.get(key)
                if isinstance(val, str) and val.strip():
                    return val.strip()
    return None


def _cli_config():
    """Return `(token, region, base_url)` from local MiniMax CLI config."""
    found_region = None
    found_base_url = None
    for path in _cli_config_paths():
        try:
            with open(path) as handle:
                blob = json.load(handle)
        except (OSError, json.JSONDecodeError, TypeError):
            continue
        if not isinstance(blob, dict):
            continue
        region = blob.get("region")
        if found_region is None and region:
            found_region = _normalize_region(region)
        base_url = blob.get("base_url") or blob.get("baseUrl")
        if found_base_url is None and isinstance(base_url, str) and base_url.strip():
            found_base_url = base_url.strip()
        token = _extract_cli_token(blob)
        if token:
            return token, (found_region or _normalize_region(region)), (
                base_url.strip() if isinstance(base_url, str) and base_url.strip() else found_base_url
            )
    return None, found_region, found_base_url


def _keychain_token(allow_ui=True):
    return keychain.read_token(KEYCHAIN_SERVICE, KEYCHAIN_ACCOUNT, allow_ui=allow_ui)


def _token(allow_ui=True):
    for key in ("MINIMAX_API_KEY", "HEADROOM_MINIMAX_TOKEN"):
        token = os.environ.get(key)
        if token and token.strip():
            return token.strip()
    kc = _keychain_token(allow_ui=allow_ui)
    if kc and kc.strip():
        return kc.strip()
    cli_tok, _, _ = _cli_config()
    return cli_tok


def cli_signed_in():
    """True when a local MiniMax CLI config holds a token."""
    token, _, _ = _cli_config()
    return bool(token)


def has_token():
    """True when any credential source has a value — never prompts."""
    return bool(_token(allow_ui=False))


def signed_in():
    """Probe used by first-run detection — never prompts."""
    return has_token()


def invalidate():
    _cache.update(t=0.0)


def _region():
    env_region = os.environ.get("MINIMAX_REGION")
    if env_region and env_region.strip():
        return _normalize_region(env_region) or REGION_GLOBAL
    if "minimax_region" in app_config._load():
        cfg_region = app_config.minimax_region()
        if cfg_region in VALID_REGIONS:
            return cfg_region
    _, cli_region, _ = _cli_config()
    if cli_region in VALID_REGIONS:
        return cli_region
    cfg_region = app_config.minimax_region()
    return cfg_region if cfg_region in VALID_REGIONS else REGION_GLOBAL


def _urls_from_base(base):
    clean = str(base).strip().rstrip("/")
    if clean.endswith("/remains"):
        return (clean,)
    return (
        f"{clean}/v1/token_plan/remains",
        f"{clean}/v1/api/openplatform/coding_plan/remains",
    )


def _candidate_urls():
    env_base = os.environ.get("MINIMAX_BASE_URL")
    if env_base and env_base.strip():
        return _urls_from_base(env_base)
    _, _, cli_base = _cli_config()
    if cli_base:
        return _urls_from_base(cli_base)
    return ENDPOINTS.get(_region(), ENDPOINTS[REGION_GLOBAL])


def _request(url, token, timeout=15):
    return http_util.request_json(
        url,
        auth=f"Bearer {token}",
        headers={"Content-Type": "application/json"},
        timeout=timeout,
    )


def _to_float(val):
    if val is None or isinstance(val, bool):
        return None
    try:
        return float(val)
    except (TypeError, ValueError):
        return None


def _to_seconds(ts):
    num = _to_float(ts)
    if num is None:
        return None
    return num / 1000.0 if num > 1e12 else num


def _window_seconds(start_ts, end_ts, default_s):
    start_s = _to_seconds(start_ts)
    end_s = _to_seconds(end_ts)
    if start_s is not None and end_s is not None and end_s > start_s:
        diff = int(round(end_s - start_s))
        if diff > 0:
            return diff
    return default_s


def _resets_in(end_ts, remains_ms, now):
    if end_ts is not None:
        resets = quota_util.resets_from_unix(end_ts, now=now)
        if resets is not None:
            return resets
    rem = _to_float(remains_ms)
    if rem is not None:
        return max(0, int(rem / 1000.0))
    return None


def _used_pct_from_fields(entry, total_key, remaining_count_key, remaining_pct_key):
    total = _to_float(entry.get(total_key))
    rem_count = _to_float(entry.get(remaining_count_key))
    if total is not None and total > 0 and rem_count is not None:
        # MiniMax mislabels remaining allowance as `*_usage_count`.
        used = max(0.0, total - rem_count)
        return quota_util.used_pct(used, total)
    rem_pct = _to_float(entry.get(remaining_pct_key))
    if rem_pct is not None:
        return quota_util.remaining_pct_to_used(rem_pct)
    return None


def _entry_has_quota(entry):
    if not isinstance(entry, dict):
        return False
    for key in (
        "current_interval_total_count",
        "current_weekly_total_count",
    ):
        val = _to_float(entry.get(key))
        if val is not None and val > 0:
            return True
    for key in (
        "current_interval_remaining_percent",
        "current_weekly_remaining_percent",
    ):
        if _to_float(entry.get(key)) is not None:
            return True
    return False


def _is_coding_model(entry):
    name = str(entry.get("model_name") or "").strip().lower()
    if not name:
        return False
    if any(kw in name for kw in _MEDIA_KEYWORDS):
        return False
    return "minimax" in name or name.startswith("m")


def _pick_entry(entries):
    valid = [e for e in entries if _entry_has_quota(e)]
    if not valid:
        dicts = [e for e in entries if isinstance(e, dict)]
        return dicts[0] if dicts else None
    coding = [e for e in valid if _is_coding_model(e)]
    pool = coding if coding else valid

    def _score(entry):
        s_pct = _used_pct_from_fields(
            entry,
            "current_interval_total_count",
            "current_interval_usage_count",
            "current_interval_remaining_percent",
        )
        w_pct = _used_pct_from_fields(
            entry,
            "current_weekly_total_count",
            "current_weekly_usage_count",
            "current_weekly_remaining_percent",
        )
        return (
            1 if s_pct is not None else 0,
            s_pct if s_pct is not None else -1.0,
            w_pct if w_pct is not None else -1.0,
        )

    # Prefer coding model entries with highest observed utilization, keeping
    # first match on ties.
    best = pool[0]
    best_score = _score(best)
    for item in pool[1:]:
        score = _score(item)
        if score > best_score:
            best = item
            best_score = score
    return best


def _extract_plan_name(*sources):
    for src in sources:
        if not isinstance(src, dict):
            continue
        for key in ("plan_name", "planName", "tier", "subscription_tier", "plan"):
            val = src.get(key)
            if isinstance(val, str) and val.strip():
                return val.strip()
            if isinstance(val, dict):
                name = val.get("name") or val.get("plan_name")
                if isinstance(name, str) and name.strip():
                    return name.strip()
    return None


def _check_base_resp(body):
    if not isinstance(body, dict):
        return
    base_resp = body.get("base_resp")
    if not isinstance(base_resp, dict):
        return
    code = base_resp.get("status_code")
    if code is None:
        return
    try:
        code_int = int(code)
    except (TypeError, ValueError):
        return
    if code_int == 0:
        return
    msg = str(base_resp.get("status_msg") or "").strip()
    low = msg.lower()
    if code_int == 2062:
        raise NoPlanError(
            "No active MiniMax Token Plan — use a Token Plan (sk-cp-…) key"
        )
    if code_int in (1004, 2049) or any(
        mark in low for mark in ("cookie", "auth", "login", "token", "unauthorized")
    ):
        raise AuthError(msg or f"MiniMax auth error ({code_int})")
    raise ValueError(msg or f"MiniMax error ({code_int})")


def _map(body, now=None):
    if not isinstance(body, dict):
        raise ValueError("MiniMax response was not a JSON object")
    _check_base_resp(body)
    now_ts = time.time() if now is None else float(now)

    data = body.get("data") if isinstance(body.get("data"), dict) else None
    models = None
    if isinstance(body.get("model_remains"), list):
        models = body["model_remains"]
    elif data is not None and isinstance(data.get("model_remains"), list):
        models = data["model_remains"]

    entry = _pick_entry(models) if models is not None else (data if data is not None else body)
    if not isinstance(entry, dict):
        return {
            **_EMPTY,
            "configured": True,
            "error": "MiniMax response had no quota windows",
            "stale": False,
            "updated_at": int(now_ts),
        }

    session_pct = _used_pct_from_fields(
        entry,
        "current_interval_total_count",
        "current_interval_usage_count",
        "current_interval_remaining_percent",
    )
    week_pct = _used_pct_from_fields(
        entry,
        "current_weekly_total_count",
        "current_weekly_usage_count",
        "current_weekly_remaining_percent",
    )

    session_window_s = _window_seconds(
        entry.get("start_time"), entry.get("end_time"), SESSION_WINDOW_S
    )
    week_window_s = _window_seconds(
        entry.get("weekly_start_time"), entry.get("weekly_end_time"), WEEK_WINDOW_S
    )

    session_resets_s = _resets_in(
        entry.get("end_time"), entry.get("remains_time"), now_ts
    )
    week_resets_s = _resets_in(
        entry.get("weekly_end_time"), entry.get("weekly_remains_time"), now_ts
    )

    session_pool = quota_util.pool(session_pct, session_resets_s, session_window_s)
    week_pool = quota_util.pool(week_pct, week_resets_s, week_window_s)

    ok = session_pool is not None or week_pool is not None
    return {
        "ok": ok,
        "configured": True,
        "error": None if ok else "MiniMax response had no quota windows",
        "plan": _extract_plan_name(entry, data, body),
        "session": session_pool,
        "week": week_pool,
        "stale": False,
        "updated_at": int(now_ts),
    }


def fetch_quota(force=False):
    now = time.time()

    token = _token()
    if not token:
        result = {
            **_EMPTY,
            "error": "Connect MiniMax in Headroom Settings",
            "stale": False,
            "updated_at": int(now),
        }
        if _cache.get("data") and _cache["data"].get("ok"):
            return cache_util.keep_stale(
                _cache, now, result["error"], _EMPTY, disk_name=DISK
            )
        _cache.update(t=now, data=result, err=None)
        return result

    if cache_util.fresh(_cache, now, CACHE_TTL_S, FAIL_TTL_S, force):
        return _cache["data"]

    last_err = "MiniMax quota unavailable"
    last_auth_required = False
    rate_limit_retry_after = None

    for url in _candidate_urls():
        try:
            body = _request(url, token)
            mapped = _map(body, now=now)
            if mapped.get("ok"):
                return cache_util.store(_cache, now, mapped, disk_name=DISK)
            last_err = mapped.get("error") or "MiniMax response had no quota windows"
        except NoPlanError as err:
            return cache_util.keep_stale(
                _cache,
                now,
                str(err),
                {**_EMPTY, "configured": True, "error": str(err)},
                disk_name=DISK,
            )
        except AuthError as err:
            last_err = str(err) or "MiniMax auth error"
            last_auth_required = True
        except urllib.error.HTTPError as err:
            if err.code == 429:
                rate_limit_retry_after = (
                    err.headers.get("Retry-After") if err.headers else None
                )
                last_err = "MiniMax HTTP 429"
                last_auth_required = False
                break
            if err.code in (401, 403):
                last_err = "MiniMax rejected the key — check your Token Plan key"
                last_auth_required = True
            else:
                last_err = f"MiniMax HTTP {err.code}"
        except (OSError, ValueError, TypeError, KeyError) as err:
            last_err = str(err) or "MiniMax error"

    if rate_limit_retry_after is not None or last_err == "MiniMax HTTP 429":
        cache_util.note_rate_limit(_cache, now, rate_limit_retry_after)

    return cache_util.keep_stale(
        _cache,
        now,
        last_err,
        {**_EMPTY, "configured": True, "error": last_err},
        disk_name=DISK,
        auth_required=last_auth_required,
    )
