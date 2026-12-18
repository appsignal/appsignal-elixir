---
bump: minor
type: deprecate
---

`Appsignal.Phoenix.LiveView.attach/0` is deprecated. Set the `instrument_phoenix_live_view` option to `true` instead. Calling `attach/0` still instruments LiveView, and emits a deprecation warning.
