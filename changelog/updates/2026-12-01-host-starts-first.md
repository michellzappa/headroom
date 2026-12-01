---
id: 2026-12-01-host-starts-first
date: 2026-12-01
kind: fixed
platforms: [mac]
refs: []
version: 2.4.1
---

**The Mac host keeps running when a source fails.** It opens its port before the first read, so the menu bar, iPhone, widgets and board connect sooner after a restart. A source that fails now drops out instead of stopping updates.
