# HTTPoison, OpenTelemetry, Plug and Phoenix are not dependencies of this
# package. Without them installed, the calls it makes into them are unknown, so
# each group applies only when its library is not installed.
unless_installed = fn app, ignores ->
  case Application.load(app) do
    :ok -> []
    {:error, {:already_loaded, ^app}} -> []
    {:error, _} -> ignores
  end
end

List.flatten([
  unless_installed.(:httpoison, [
    {"lib/appsignal/httpoison.ex", :unknown_function}
  ]),
  unless_installed.(:plug, [
    {"lib/appsignal/plug.ex", :unknown_function},
    {"lib/appsignal/plug/metadata.ex", :unknown_function}
  ]),
  unless_installed.(:opentelemetry, [
    {"lib/appsignal/opentelemetry/resource.ex", :unknown_function},
    {"lib/appsignal/opentelemetry/sdk.ex", :unknown_function}
  ]),
  unless_installed.(:opentelemetry_exporter, [
    {"lib/appsignal/logs/opentelemetry.ex", :unknown_function},
    {"lib/appsignal/logs/opentelemetry/exporter.ex", :unknown_function}
  ]),
  unless_installed.(:opentelemetry_experimental, [
    {"lib/appsignal/metrics/opentelemetry.ex", :unknown_function},
    {"test/support/collector_mode.ex", :unknown_function}
  ]),
  unless_installed.(:phoenix, [
    {"lib/appsignal/phoenix/template/eex_engine.ex", :unknown_function},
    {"lib/appsignal/phoenix/template/exs_engine.ex", :unknown_function}
  ])
])
