---
bump: patch
type: fix
---

Fixed a performance issue when AppSignal is not active, such as in a test suite. Before this change, AppSignal attached its Ecto, Oban, Finch, Tesla, Absinthe and Broadway integrations whether it was active or not. Without a `hostname` configured, every Ecto query and Oban job then looked up the hostname of the machine. AppSignal now attaches these integrations only when it is active. When its configuration is reloaded, it attaches or detaches them to match.
