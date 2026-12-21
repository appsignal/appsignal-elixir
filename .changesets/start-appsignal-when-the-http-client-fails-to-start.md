---
bump: patch
type: fix
---

Start AppSignal, and keep it running, when its internal HTTP client fails to start, such as when `SSLKEYLOGFILE` points into a directory that does not exist or, depending on the installed version of the client, is set to an empty string. AppSignal now logs a warning that check-ins are not sent until it restarts. Before this change, AppSignal failed to start, so a release did not boot, and when this happened as the client restarted later, AppSignal stopped and took a release's node down with it.
