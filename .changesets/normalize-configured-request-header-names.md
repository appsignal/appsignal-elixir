---
bump: patch
type: fix
---

Report request headers configured with uppercase letters or underscores in the `request_headers` option, such as `Accept-Language` or `accept_language`. Before this change, only a name in lowercase and with dashes, such as `accept-language`, matched a request header.
