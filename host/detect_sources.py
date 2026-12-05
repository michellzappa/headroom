"""Cheap local probes for first-run source defaults.

No network. Used to seed ~/.headroom/sources.json so a Claude-only machine
doesn't poll empty Codex/Cursor (and vice versa). Stdlib only.

Keychain presence checks go through `keychain.read_token(..., allow_ui=False)`
so first-run seeding never pops SecurityAgent — the old `/usr/bin/security`
probes could, and they also missed iCloud Keychain–synced PATs.
"""

from __future__ import annotations

import json
import os
import sqlite3

import antigravity_usage
import app_config
import copilot_usage
import gemini_usage
import grok_usage
import jetbrains_usage
import keychain
import minimax_usage
import oauth_usage
import windsurf_usage
import zed_usage


def _headroom_token(service, account):
    """True when Headroom has a Keychain PAT — never prompts."""
    return bool(keychain.read_token(service, account, allow_ui=False))


def claude_signed_in():
    return oauth_usage.credentials_present()


def codex_signed_in():
    home = os.environ.get("CODEX_HOME") or os.path.expanduser("~/.codex")
    path = os.path.join(home, "auth.json")
    try:
        with open(path) as handle:
            blob = json.load(handle)
        return bool((blob.get("tokens") or {}).get("access_token"))
    except (OSError, json.JSONDecodeError, TypeError):
        return False


def cursor_signed_in():
    path = os.path.expanduser(
        "~/Library/Application Support/Cursor/User/globalStorage/state.vscdb"
    )
    if not os.path.isfile(path):
        return False
    try:
        con = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
        try:
            row = con.execute(
                "SELECT value FROM ItemTable WHERE key = ?",
                ("cursorAuth/accessToken",),
            ).fetchone()
        finally:
            con.close()
    except sqlite3.Error:
        return False
    if not row or row[0] is None:
        return False
    val = row[0]
    if isinstance(val, bytes):
        val = val.decode("utf-8", errors="replace")
    return bool(str(val).strip())


def vercel_signed_in():
    path = os.path.expanduser(
        "~/Library/Application Support/com.vercel.cli/auth.json"
    )
    try:
        with open(path) as handle:
            blob = json.load(handle)
        return bool(blob.get("token") or blob.get("refreshToken"))
    except (OSError, json.JSONDecodeError, TypeError):
        return False


def git_available():
    root = app_config.dev_root()
    if not os.path.isdir(root):
        return False
    # Cheap: root itself is a repo, or any immediate child is.
    if os.path.isdir(os.path.join(root, ".git")):
        return True
    try:
        for name in os.listdir(root):
            if os.path.isdir(os.path.join(root, name, ".git")):
                return True
    except OSError:
        return False
    return False


def github_signed_in():
    if os.environ.get("HEADROOM_GITHUB_TOKEN") or os.environ.get("GITHUB_TOKEN"):
        return True
    if _headroom_token(
            "com.centaur-labs.headroom.github", "access-token"):
        return True
    hosts = os.path.expanduser("~/.config/gh/hosts.yml")
    return os.path.isfile(hosts)


def supabase_signed_in():
    if os.environ.get("SUPABASE_ACCESS_TOKEN"):
        return True
    if _headroom_token(
            "com.centaur-labs.headroom.supabase", "access-token"):
        return True
    path = os.path.expanduser("~/.supabase/access-token")
    try:
        with open(path) as handle:
            return bool(handle.read().strip())
    except OSError:
        return False


def plausible_signed_in():
    if (os.environ.get("PLAUSIBLE_API_KEY")
            or os.environ.get("HEADROOM_PLAUSIBLE_TOKEN")):
        return True
    return _headroom_token(
        "com.centaur-labs.headroom.plausible", "access-token")


def posthog_signed_in():
    if (os.environ.get("POSTHOG_PERSONAL_API_KEY")
            or os.environ.get("HEADROOM_POSTHOG_TOKEN")):
        return True
    return _headroom_token(
        "com.centaur-labs.headroom.posthog", "access-token")


def sentry_signed_in():
    if (os.environ.get("SENTRY_AUTH_TOKEN")
            or os.environ.get("HEADROOM_SENTRY_TOKEN")):
        return True
    return _headroom_token(
        "com.centaur-labs.headroom.sentry", "access-token")


def datadog_signed_in():
    if ((os.environ.get("DD_API_KEY") or os.environ.get("HEADROOM_DATADOG_API_KEY"))
            and (os.environ.get("DD_APP_KEY")
                 or os.environ.get("DD_APPLICATION_KEY")
                 or os.environ.get("HEADROOM_DATADOG_APP_KEY"))):
        return True
    return (
        _headroom_token("com.centaur-labs.headroom.datadog", "api-key")
        and _headroom_token("com.centaur-labs.headroom.datadog", "app-key")
    )


def axiom_signed_in():
    if (os.environ.get("AXIOM_TOKEN")
            or os.environ.get("AXIOM_API_TOKEN")
            or os.environ.get("HEADROOM_AXIOM_TOKEN")):
        return True
    if _headroom_token(
            "com.centaur-labs.headroom.axiom", "access-token"):
        return True
    for path in (
        os.path.join(os.getcwd(), ".axiom.toml"),
        os.path.expanduser("~/.axiom.toml"),
    ):
        try:
            with open(path) as handle:
                if "token" in handle.read():
                    return True
        except OSError:
            continue
    return False


def openrouter_signed_in():
    if (os.environ.get("OPENROUTER_API_KEY")
            or os.environ.get("HEADROOM_OPENROUTER_TOKEN")):
        return True
    return _headroom_token(
        "com.centaur-labs.headroom.openrouter", "access-token")


def ai_gateway_signed_in():
    if (os.environ.get("AI_GATEWAY_API_KEY")
            or os.environ.get("HEADROOM_AI_GATEWAY_TOKEN")
            or os.environ.get("VERCEL_OIDC_TOKEN")):
        return True
    return _headroom_token(
        "com.centaur-labs.headroom.ai-gateway", "access-token")


def minimax_signed_in():
    if (os.environ.get("MINIMAX_API_KEY")
            or os.environ.get("HEADROOM_MINIMAX_TOKEN")):
        return True
    if _headroom_token(
            minimax_usage.KEYCHAIN_SERVICE, minimax_usage.KEYCHAIN_ACCOUNT):
        return True
    return minimax_usage.cli_signed_in()


def local_available():
    return True


def claude_status_available():
    """Public status page — no local credential; on by default."""
    return True


PROBES = {
    "claude": claude_signed_in,
    "claude-status": claude_status_available,
    "codex": codex_signed_in,
    "cursor": cursor_signed_in,
    "copilot": copilot_usage.signed_in,
    "gemini": gemini_usage.signed_in,
    "antigravity": antigravity_usage.signed_in,
    "windsurf": windsurf_usage.signed_in,
    "jetbrains": jetbrains_usage.signed_in,
    "zed": zed_usage.signed_in,
    "grok": grok_usage.signed_in,
    "minimax": minimax_signed_in,
    "vercel": vercel_signed_in,
    "git": git_available,
    "github": github_signed_in,
    "local": local_available,
    "supabase": supabase_signed_in,
    "plausible": plausible_signed_in,
    "posthog": posthog_signed_in,
    "sentry": sentry_signed_in,
    "datadog": datadog_signed_in,
    "axiom": axiom_signed_in,
    "openrouter": openrouter_signed_in,
    "ai-gateway": ai_gateway_signed_in,
}


def detected_map():
    """{source_id: bool} for every known probe (missing ids omitted)."""
    out = {}
    for sid, probe in PROBES.items():
        try:
            out[sid] = bool(probe())
        except Exception:
            out[sid] = False
    return out


def suggested_enabled(source_ids, quota_ids=None):
    """First-run enabled flags: on only when a local credential/path exists.

    If no coding provider is detected, enable all quota sources so the UI
    still surfaces sign-in errors instead of an empty overview.
    """
    detected = detected_map()
    enabled = {sid: bool(detected.get(sid, False)) for sid in source_ids}
    if quota_ids is None:
        quota_ids = ("claude", "codex", "cursor")
    known = set(quota_ids)
    selected = [sid for sid in source_ids if sid in known]
    if selected and not any(enabled[sid] for sid in selected):
        for sid in selected:
            enabled[sid] = True
    # Local servers need no auth and are useful on day one.
    if "local" in enabled:
        enabled["local"] = True
    return enabled
