---
bump: minor
type: change
---

A repo attached with `Appsignal.Ecto.attach/2` is now instrumented only while AppSignal is active and the `instrument_ecto` option is on, like the repos in the `ecto_repos` option. When AppSignal's configuration is reloaded, the repo is attached or detached to match. Use the new `Appsignal.Ecto.detach/2` to stop instrumenting a repo attached with `Appsignal.Ecto.attach/2`.
