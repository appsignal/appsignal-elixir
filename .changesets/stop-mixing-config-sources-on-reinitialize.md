---
bump: patch
type: fix
---

Stop printing a deprecation warning about the `skip_session_data` config option when the AppSignal configuration is initialized again, such as when the `:appsignal` application restarts, if the option is not set. Before this change, initializing the configuration again also made the diagnose report list every option as set in the application config, and kept options whose `APPSIGNAL_*` environment variable had been removed in the meantime.
