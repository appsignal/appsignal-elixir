defmodule AppsignalTest.Integration.Release.ApplicationsTest do
  use ExUnit.Case
  alias AppsignalTest.Release

  @moduletag :release

  setup_all do
    %{applications: Release.applications(Release.build())}
  end

  if Appsignal.Dependencies.present?(:appsignal_opentelemetry) do
    test "loads the OpenTelemetry SDK without starting it", %{applications: applications} do
      # opentelemetry_api has no application callback, so starting it starts
      # nothing, and the libraries that call it list it as a regular
      # application.
      opentelemetry =
        for {name, mode} <- applications,
            String.starts_with?(to_string(name), "opentelemetry"),
            name != :opentelemetry_api,
            into: %{},
            do: {name, mode}

      assert %{opentelemetry: :load, opentelemetry_exporter: :load} = opentelemetry
      assert opentelemetry |> Map.values() |> Enum.uniq() == [:load]
    end
  else
    test "has no OpenTelemetry applications", %{applications: applications} do
      names = applications |> Map.keys() |> Enum.map(&to_string/1)
      refute Enum.any?(names, &String.starts_with?(&1, "opentelemetry"))
    end
  end
end
