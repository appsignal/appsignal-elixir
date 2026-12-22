---
bump: patch
type: change
---

The `otp_app` config option now accepts a list of OTP apps. When the `ecto_repos` config option is not set, the Ecto integration attaches to the Ecto repos of each OTP app in this list. When `ecto_repos` is set, the integration attaches only to the repos in `ecto_repos`. In both cases, the integration reads the `:telemetry_prefix` of each repo from the OTP apps in the list.
