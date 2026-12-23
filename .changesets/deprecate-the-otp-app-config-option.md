---
bump: patch
type: deprecate
---

Deprecate the `otp_app` config option in favor of `otp_apps`, which takes a list of OTP app names. The `otp_app` option keeps working: AppSignal adds its value to `otp_apps`. Replace `otp_app: :my_app` with `otp_apps: [:my_app]`, or `APPSIGNAL_OTP_APP` with `APPSIGNAL_OTP_APPS`.
