---
bump: patch
type: fix
---

Fix a performance issue in the Ecto and Oban integrations when AppSignal is not active, such as in a test suite. Before this change, they built their metrics for every query and job, which AppSignal does not send when it is not active. Without a `hostname` configured, this also looked up the hostname of the machine every time. They now skip these metrics when AppSignal is not active.
