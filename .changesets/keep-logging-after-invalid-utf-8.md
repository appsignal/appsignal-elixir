---
bump: patch
type: fix
---

Keep sending logs after a log message that is not valid UTF-8, such as one with bytes from a request header. AppSignal now replaces the invalid bytes with the replacement character (U+FFFD). Before this change, such a message made `Appsignal.Logger.Handler` raise an error, and Erlang's `:logger` then removed the handler, so no more logs were sent until the application restarted.
