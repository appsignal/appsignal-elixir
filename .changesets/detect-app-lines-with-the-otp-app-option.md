---
bump: patch
type: fix
---

Fix the app lines in backtraces for apps whose AppSignal name is different from their OTP application name. AppSignal now uses the `otp_app` option to find the lines from your app. For an umbrella app, set `otp_app` to a list of its apps, such as `[:shop, :shop_web]`.
