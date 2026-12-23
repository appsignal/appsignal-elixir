---
bump: minor
type: add
---

Add the `otp_apps` config option, a list of the app's OTP app names, and its `APPSIGNAL_OTP_APPS` environment variable, which takes comma-separated names. AppSignal now uses these names to detect the app lines in an error's backtrace: a line is an app line when it comes from one of the listed OTP apps. An umbrella app lists all of its OTP apps, such as `otp_apps: [:my_app, :my_app_web]`, so that the lines from each of them are marked as app lines.
