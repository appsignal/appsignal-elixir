---
bump: patch
type: fix
---

Close the span of a Finch or Tesla request, an Oban job, a Broadway message or processor, an Absinthe operation, an Ecto transaction, or a LiveView or LiveComponent event, along with any span left open inside it, when it ends. Before this change, a span the instrumented code left open was closed in place of the integration's span, which was never reported.
