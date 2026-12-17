---
bump: patch
type: change
---

Log a warning when a metric name does not follow AppSignal's metric naming rules: up to 240 lowercase letters, digits, dots and underscores, starting with a letter. `Appsignal.set_gauge/3`, `Appsignal.increment_counter/3` and `Appsignal.add_distribution_value/3` log it once for each such name, and still send the metric. A metric name that is not a string, such as an atom, is now logged and dropped, instead of raising an `ArgumentError`.
