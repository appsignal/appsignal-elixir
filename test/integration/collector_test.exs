if Appsignal.Dependencies.present?(:appsignal_opentelemetry) and
     Appsignal.Dependencies.present?(:plug_cowboy) do
  defmodule AppsignalTest.Integration.CollectorTest do
    use ExUnit.Case
    import AppsignalTest.Collector
    import AppsignalTest.OTLP
    alias AppsignalTest.{HTTPServer, Runner}

    @language_integration "elixir-#{Application.spec(:appsignal, :vsn)}"

    setup do
      start_supervised!(HTTPServer)
      :ok
    end

    test "sends the spans it holds to the collector when the VM stops" do
      {output, status} =
        Runner.run("collector", %{"APPSIGNAL_COLLECTOR_ENDPOINT" => HTTPServer.url("")})

      assert status == 0, output
      assert output =~ "mode: collector"

      span_exports = span_exports()
      assert [%{name: "runner span"}] = spans(span_exports)

      assert %{
               "appsignal.config.name" => "AppSignal runner",
               "appsignal.config.environment" => "test",
               "appsignal.config.push_api_key" => "00000000-0000-0000-0000-000000000000",
               "appsignal.config.language_integration" => @language_integration
             } = resource(span_exports)
    end

    test "leaves OpenTelemetry stopped without a collector endpoint" do
      {output, status} = Runner.run("collector")

      assert status == 0, output
      assert output =~ "mode: agent"
      assert output =~ "started: []"
      assert span_exports() == []
    end
  end
end
