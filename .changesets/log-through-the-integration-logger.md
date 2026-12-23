---
bump: patch
type: change
---

Log AppSignal's own warnings and errors to the AppSignal log, `appsignal.log` or stdout as set by the `log` option, rather than to the application's logger. Deprecation warnings, and errors that keep AppSignal from starting, are also printed to stderr.
