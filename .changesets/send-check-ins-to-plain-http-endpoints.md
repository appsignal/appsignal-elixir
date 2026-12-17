---
bump: patch
type: fix
---

Send check-ins to a logging endpoint configured with a plain `http://` URL, such as a local proxy. Before this change, every check-in request to such an endpoint failed with `:badarg`, and with check-ins sent more often than every two seconds, the repeated failures could stop the AppSignal application and, in a release, the node.
