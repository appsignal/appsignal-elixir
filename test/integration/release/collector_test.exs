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

    test "boots in collector mode and sends its spans, metrics and logs on stop", %{path: path} do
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
               "appsignal.config.name" => {:string_value, "AppSignal runner"},
               "appsignal.config.environment" => {:string_value, "test"},
               "appsignal.config.push_api_key" =>
                 {:string_value, "00000000-0000-0000-0000-000000000000"},
               "appsignal.config.language_integration" => {:string_value, @language_integration},
               "appsignal.config.filter_request_payload" => {:array_value, []},
               "appsignal.config.send_request_payload" => {:bool_value, true}
             } = resource(span_exports)

      metric_exports = metric_exports()
      assert resource(metric_exports) == resource(span_exports)
      assert %{"release_counter" => counter} = Map.new(metrics(metric_exports))
      assert points(counter) == [{1, %{}}]

      assert [%{body: %{value: {:string_value, "release line"}}}] = logs(log_exports())
    end
  end
end
