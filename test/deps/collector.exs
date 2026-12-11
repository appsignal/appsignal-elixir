# The OpenTelemetry packages collector mode sends data with, and the libraries
# AppsignalTest.HTTPServer runs on, which receives that data in the tests.
{server, _binding} = Code.eval_file("test/deps/shared/http_server.exs")

# test/app installs them through appsignal_opentelemetry, as applications do,
# so that its OpenTelemetry applications are loaded but not started. This
# project cannot depend on that package, which depends on this project.
opentelemetry =
  case System.get_env("_APPSIGNAL_AS_DEPENDENCY") do
    "true" ->
      [{:appsignal_opentelemetry, ">= 0.0.0", path: "packages/opentelemetry"}]

    _ ->
      [
        {:opentelemetry, ">= 0.0.0"},
        {:opentelemetry_api, ">= 0.0.0"},
        {:opentelemetry_exporter, ">= 0.0.0"},
        {:opentelemetry_experimental, ">= 0.0.0"},
        {:opentelemetry_api_experimental, ">= 0.0.0"}
      ]
  end

opentelemetry ++ server
