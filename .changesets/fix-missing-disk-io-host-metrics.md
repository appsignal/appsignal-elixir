---
bump: patch
type: fix
integrations: all
---

Fix disk IO host metrics missing for some minutes. When fewer disk operations were in flight than a minute before, which happens often on busy disks, no disk IO metrics were reported for any disk that minute.
