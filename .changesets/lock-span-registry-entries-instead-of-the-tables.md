---
bump: patch
type: change
---

Improve the performance of applications that create spans in many processes at the same time. Before this change, those processes waited on each other to register and close their spans.
