# Milestones

The factory reads this file. The house rules for milestones are in
[michellzappa/factory standards/factory.md §4](https://github.com/michellzappa/factory/blob/main/standards/factory.md#4-milestones).
This file holds only Headroom's milestones. The first row that still has open
issues is the active milestone.

| Rank | Milestone | Meaning | Exit test (mz, by hand) |
|---|---|---|---|
| 1 | Host merge Phase 1 | The Swift host library from [host-merge.md](host-merge.md) Phase 1: skeleton, HTTP, routing, auth, Bonjour, config read, byte cache and `/health`. Every source still proxies to the Python host on a second port. The two decisions in host-merge.md "Decisions to settle before Phase 1" come first, as `needs-decision` issues. | The menu bar, the iPhone app, the widgets and the board show the same data as before, through the Swift host. `/health` answers. |
| 2 | Later | Everything that is not a dependency of the active exit test. | None. |

## Decisions

- 2026-12-01: the first milestone is host merge Phase 1, as
  [backlog.md](backlog.md) recommends. The split of `headroom_server.py` into
  three modules is dropped, because the merge replaces that code.

## Closed milestones

None yet.
