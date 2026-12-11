defmodule AppsignalOpentelemetry.MixProject do
  use Mix.Project

  @source_url "https://github.com/appsignal/appsignal-elixir"
  @version "2.18.1"

  def project do
    [
      app: :appsignal_opentelemetry,
      version: @version,
      description: description(),
      package: package(),
      elixir: "~> 1.14",
      deps: deps(),
      aliases: aliases()
    ]
  end

  # A plain `mix hex.publish` builds the docs first, which compiles appsignal.
  # With the :hex option, Mix builds appsignal without its own dependencies,
  # so that fails. Publish the package only.
  defp aliases do
    ["hex.publish": "hex.publish package"]
  end

  defp description do
    "Installs the OpenTelemetry packages AppSignal for Elixir needs to send " <>
      "its data to an AppSignal collector"
  end

  defp package do
    %{
      files: ["mix.exs", "README.md", "CHANGELOG.md", "LICENSE"],
      maintainers: ["Jeff Kreeftmeijer", "Tom de Bruijn"],
      licenses: ["MIT"],
      links: %{
        "Changelog" => "#{@source_url}/blob/main/packages/opentelemetry/CHANGELOG.md",
        "GitHub" => @source_url
      }
    }
  end

  # AppSignal starts the OpenTelemetry SDK itself, after configuring it, and
  # only when it sends its data to a collector. An application that depends on
  # this package would otherwise start the SDK before AppSignal, with its
  # defaults. The opentelemetry application cannot be included as well,
  # because opentelemetry_experimental lists it as a regular application, and
  # a release refuses an application that is both. So it is left out of this
  # package's applications instead, and releases get it through
  # opentelemetry_experimental.
  def application do
    [included_applications: [:opentelemetry_exporter, :opentelemetry_experimental]]
  end

  # AppSignal starts the SDK and exports through internals of these packages,
  # so the requirements admit only the releases its tests run with.
  defp deps do
    [
      appsignal(),
      {:opentelemetry, "~> 1.7.0", runtime: false},
      {:opentelemetry_api, "~> 1.5.0"},
      {:opentelemetry_exporter, "~> 1.11.0"},
      {:opentelemetry_experimental, "~> 0.6.0"},
      {:opentelemetry_api_experimental, "~> 0.6.0"}
    ]
  end

  # Hex keeps a dependency in the package only when it has the :hex option,
  # but also resolves a dependency with that option as a Hex package, without
  # the dependencies of its own that a path dependency brings.
  defp appsignal do
    requirement = "== " <> @version

    if publishing?() do
      {:appsignal, requirement, path: "../..", hex: :appsignal}
    else
      {:appsignal, requirement, path: "../.."}
    end
  end

  defp publishing? do
    Enum.any?(["hex.build", "hex.publish"], &(&1 in System.argv()))
  end
end
