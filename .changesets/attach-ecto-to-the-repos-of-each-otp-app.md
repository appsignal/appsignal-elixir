---
bump: patch
type: change
---

The `otp_app` config option now accepts a list of OTP apps. When the `ecto_repos` config option is not set, the Ecto integration attaches to each listed app’s Ecto repos using that app’s telemetry prefixes. When `ecto_repos` is set, the integration attaches only to the repos in `ecto_repos`.
