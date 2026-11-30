# AppSignal OpenTelemetry for Elixir

A companion package for [`appsignal`](https://hex.pm/packages/appsignal). It
installs the OpenTelemetry packages that AppSignal for Elixir needs to send
its data to an AppSignal collector. Add it next to `appsignal` in the
dependencies in your `mix.exs` file:

```elixir
defp deps do
  [
    {:appsignal, "~> 3.0"},
    {:appsignal_opentelemetry, "~> 3.0"}
  ]
end
```

Then set the `collector_endpoint` option to the address of your collector.

This package has no code of its own. It depends on `appsignal` and on the
OpenTelemetry packages, and its version is kept in step with `appsignal`, so
`appsignal_opentelemetry` X.Y.Z always pairs with `appsignal` X.Y.Z.

AppSignal configures and starts OpenTelemetry itself. Configuring
OpenTelemetry in the same application is not supported.
