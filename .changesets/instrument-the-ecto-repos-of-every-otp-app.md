---
bump: minor
type: change
---

Instrument the Ecto repos of every OTP app in the `otp_apps` config option, such as each app of an umbrella app. AppSignal reads the `ecto_repos` of each listed OTP app, and reads each repo's `telemetry_prefix` from the OTP app that configures that repo.
