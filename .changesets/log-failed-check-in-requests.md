---
bump: patch
type: fix
---

Log a failed check-in transmission when AppSignal's internal HTTP client raises or exits during the request, such as while it restarts. Before this change, those failures crashed the check-in scheduler, and with check-ins sent more often than every two seconds, the repeated crashes could stop the AppSignal application and, in a release, the node.
