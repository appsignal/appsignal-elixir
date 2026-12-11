---
bump: patch
type: fix
---

Fix an `ArgumentError` raised when `Appsignal.Span.set_attribute/3` is given an integer outside the 64-bit range. AppSignal now sets such an integer on the span as text starting with `bigint:`, as it does for metric tags, log metadata and sample data.
