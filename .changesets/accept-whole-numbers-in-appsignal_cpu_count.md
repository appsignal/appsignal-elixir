---
bump: patch
type: fix
---

Fix AppSignal failing to start when `APPSIGNAL_CPU_COUNT` is set to a whole number, such as `2`. A value that is not a number is now ignored with a warning, instead of stopping AppSignal from starting.
