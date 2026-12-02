---
bump: patch
type: fix
---

Keep instrumenting Phoenix, LiveView, Finch, Tesla, Oban, Broadway, Absinthe and Ecto after an error in AppSignal's handling of one of their events. The error is logged, and the integration keeps handling later events. Before this change, it stopped instrumenting that event until the application restarted.
