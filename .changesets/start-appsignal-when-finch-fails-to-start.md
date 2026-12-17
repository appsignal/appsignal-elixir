---
bump: patch
type: fix
---

Start AppSignal, and keep it running, when its HTTP client, Finch, fails to start, such as when `SSLKEYLOGFILE` points into a missing directory, or is set to an empty string with Finch 0.23 or older. AppSignal now logs a warning that check-ins are not sent until it restarts. Before this change, AppSignal failed to start, so a release did not boot, and when this happened as Finch restarted later, AppSignal stopped and took a release's node down with it.
