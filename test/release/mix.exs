# An application that depends on this package, which AppsignalTest.Release
# builds as a release, so the tests in test/integration/release start
# AppSignal from a release's boot script. With the collector dependency set, it
# also depends on appsignal_opentelemetry.
defmodule AppsignalReleaseApp.MixProject do
  use Mix.Project

  def project do
    set = System.get_env("_APPSIGNAL_TEST_DEPS", "none")

    # Read by the package's mix.exs, which leaves out its test support and
    # dependency set when built as a dependency.
    System.put_env("_APPSIGNAL_AS_DEPENDENCY", "true")

    [
      app: :appsignal_release_app,
      version: "0.0.0",
      elixir: "~> 1.14",
      deps: [{:appsignal, path: "../.."} | opentelemetry(set)],
      lockfile: "../../deps/release/#{set}/mix.lock",
      deps_path: "../../deps/release/#{set}",
      build_path: "../../_build/release/#{set}"
    ]
  end

  def application do
    [mod: {AppsignalReleaseApp, []}, extra_applications: [:logger]]
  end

  defp opentelemetry("collector") do
    [{:appsignal_opentelemetry, path: "../../packages/opentelemetry"}]
  end

  defp opentelemetry(_set), do: []
end
