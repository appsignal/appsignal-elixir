defmodule AppsignalTest.Integration.Release.ApplicationsTest do
  use ExUnit.Case
  alias AppsignalTest.Release

  @moduletag :release

  setup_all do
    %{applications: Release.applications(Release.build())}
  end

  if Appsignal.Dependencies.present?(:appsignal_opentelemetry) do
    test "loads the OpenTelemetry SDK without starting it", %{applications: applications} do
      # The API applications have no application callback, so starting them
      # starts nothing, and the libraries that call them list them as regular
      # applications.
      opentelemetry =
        for {name, mode} <- applications,
            String.starts_with?(to_string(name), "opentelemetry"),
            name not in [:opentelemetry_api, :opentelemetry_api_experimental],
            into: %{},
            do: {name, mode}

      assert %{
               opentelemetry: :load,
               opentelemetry_exporter: :load,
               opentelemetry_experimental: :load
             } = opentelemetry

      assert opentelemetry |> Map.values() |> Enum.uniq() == [:load]
    end
  else
    test "has no OpenTelemetry applications", %{applications: applications} do
      names = applications |> Map.keys() |> Enum.map(&to_string/1)
      refute Enum.any?(names, &String.starts_with?(&1, "opentelemetry"))
    end
  end
end
