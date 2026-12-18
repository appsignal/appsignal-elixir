---
bump: minor
type: add
---

Add the `instrument_phoenix_live_view` option, to turn on the automatic instrumentation of LiveView and LiveComponent events. It's `false` by default. Set it with `config :appsignal, :config, instrument_phoenix_live_view: true` or the `APPSIGNAL_INSTRUMENT_PHOENIX_LIVE_VIEW` environment variable.
