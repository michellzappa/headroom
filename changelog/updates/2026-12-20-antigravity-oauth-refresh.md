---
id: 2026-12-20-antigravity-oauth-refresh
date: 2026-12-20
kind: fixed
platforms: [mac]
refs: []
version: 2.4.6
---

**Antigravity quota stays fresh when Antigravity and `agy` are closed.** Headroom now refreshes expired `antigravity-oauth-token` access tokens via their `refresh_token` instead of going stale with "Antigravity is not running" an hour after closing `agy`.
