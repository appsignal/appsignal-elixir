if Appsignal.Dependencies.present?(:appsignal_opentelemetry) and
     Appsignal.Dependencies.present?(:plug_cowboy) do
  defmodule AppsignalTest.Integration.Release.CollectorTest do
    use ExUnit.Case
    import AppsignalTest.Collector
    import AppsignalTest.OTLP
    alias AppsignalTest.{HTTPServer, Release}

    @moduletag :release

    @language_integration "elixir-#{Application.spec(:appsignal, :vsn)}"

    setup_all do
      %{path: Release.build()}
    end

    setup do
      start_supervised!(HTTPServer)
      :ok
    end

    test "boots in collector mode and sends its spans and metrics as it stops", %{path: path} do
      {port, output} = Release.start(path, %{"APPSIGNAL_COLLECTOR_ENDPOINT" => HTTPServer.url()})
      assert output =~ "mode: collector"
      assert output =~ "sdk: running"

      # OpenTelemetry's supervisors kill a process that has not stopped five
      # seconds after they asked it to, and the spans it holds with it.
      {output, status, time} = Release.stop(port)
      assert status == 0, output
      assert time < 4_000

      span_exports = span_exports()
      assert [%{name: "release span"}] = spans(span_exports)

      assert %{
               "appsignal.config.name" => "AppSignal runner",
               "appsignal.config.environment" => "test",
               "appsignal.config.push_api_key" => "00000000-0000-0000-0000-000000000000",
               "appsignal.config.language_integration" => @language_integration
             } = resource(span_exports)

      assert %{"release_counter" => counter} = Map.new(metrics(metric_exports()))
      assert points(counter) == [{1, %{}}]
    end
  end
end
