---
bump: patch
type: fix
---

Fix an `ArgumentError` raised when a metric tag, log metadata or sample data holds an integer below the 64-bit range. This affects `Appsignal.set_gauge/3`, `Appsignal.increment_counter/3`, `Appsignal.add_distribution_value/3`, the `Appsignal.Logger` functions, `Appsignal.Span.set_sample_data/3` and `Appsignal.Span.set_sample_data_if_nil/3`. AppSignal now sends such an integer as text starting with `bigint:`, as it already did for integers above the 64-bit range.
