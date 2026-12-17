---
bump: patch
type: fix
---

Restart AppSignal's HTTP client, Finch, after its supervisor is killed. Before this change, AppSignal tried to start Finch again before Finch's old processes had stopped, failed every attempt within a few milliseconds, and stopped the AppSignal application and, in a release, the node. The logs only showed `Application appsignal exited: shutdown`.
