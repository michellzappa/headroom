---
id: 2026-12-06-cache-quota-samples-reads
date: 2026-12-06
kind: fixed
platforms: [mac]
refs: []
---

**Changing provider colors, names, or order in Settings now applies immediately.** Headroom caches parsed quota sample history in memory between writes instead of re-reading the entire sample log per pool on every document rebuild, eliminating 8-second request timeouts on large logs.
