if Appsignal.Dependencies.present?(:appsignal_opentelemetry) and
     Appsignal.Dependencies.present?(:plug_cowboy) do
  defmodule AppsignalTest.Integration.Collector.SDKTest do
    use ExUnit.Case
    import AppsignalTest.Collector
    import AppsignalTest.OTLP
    alias AppsignalTest.{HTTPServer, Runner}

    @language_integration "elixir-#{Application.spec(:appsignal, :vsn)}"

    setup do
      start_supervised!(HTTPServer)
      :ok
    end

    test "sends the spans and metrics it holds to the collector when the VM stops" do
      {output, status} =
        Runner.run("sdk", %{"APPSIGNAL_COLLECTOR_ENDPOINT" => HTTPServer.url("")})

      assert status == 0, output
      assert output =~ "mode: collector"
      assert output =~ "started: [:opentelemetry_exporter]"

      span_exports = span_exports()
      assert [%{name: "runner span"}] = spans(span_exports)

      assert %{
               "appsignal.config.name" => "AppSignal runner",
               "appsignal.config.environment" => "test",
               "appsignal.config.push_api_key" => "00000000-0000-0000-0000-000000000000",
               "appsignal.config.language_integration" => @language_integration
             } = resource(span_exports)

      metric_exports = metric_exports()
      assert resource(metric_exports) == resource(span_exports)
      assert %{"runner_counter" => counter} = Map.new(metrics(metric_exports))
      assert points(counter) == [{2, %{"tag" => "value"}}]
    end

    test "leaves OpenTelemetry stopped without a collector endpoint" do
      {output, status} = Runner.run("sdk")

      assert status == 0, output
      assert output =~ "mode: agent"
      assert output =~ "started: []"
      assert span_exports() == []
      assert metric_exports() == []
    end
  end
end
