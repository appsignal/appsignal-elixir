---
bump: patch
type: change
---

Configure new installations with the `otp_apps` config option. The `mix appsignal.install` task now writes `otp_apps: [:my_app]` to `config/appsignal.exs`, or prints the `APPSIGNAL_OTP_APPS` environment variable, instead of the deprecated `otp_app` option.
