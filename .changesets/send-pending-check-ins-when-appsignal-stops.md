---
bump: patch
type: fix
---

Send the check-ins that are waiting to be sent when AppSignal stops, such as when a release shuts down. Before this change, those check-ins were lost.
