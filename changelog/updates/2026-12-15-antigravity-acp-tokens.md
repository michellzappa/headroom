---
id: 2026-12-15-antigravity-acp-tokens
date: 2026-12-15
kind: fixed
platforms: [mac]
refs: []
version: 2.4.5
---

**Antigravity quota works when `agy` runs in a custom data directory.** Headroom now picks up `agy` OAuth tokens from ACP and custom `--gemini-dir` / `--app-data-dir` homes (including T3 Code sessions), so Antigravity stays fresh instead of going stale when the default CLI token expires.
