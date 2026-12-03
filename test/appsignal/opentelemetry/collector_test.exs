if Appsignal.Dependencies.present?(:appsignal_opentelemetry) and
     Appsignal.Dependencies.present?(:plug_cowboy) do
  defmodule Appsignal.OpenTelemetry.CollectorTest do
    use ExUnit.Case
    import AppsignalTest.Utils, only: [capture_integration_log: 1, until: 1]
    alias Appsignal.OpenTelemetry
    alias AppsignalTest.HTTPServer
    import AppsignalTest.Collector

    setup do
      start_supervised!(Appsignal.FakeNif)
      start_supervised!(HTTPServer)

      on_exit(fn ->
        OpenTelemetry.stop()
        OpenTelemetry.start(%{})
      end)
    end

    defp start(config) do
      capture_integration_log(fn -> send(self(), {:mode, OpenTelemetry.start(config)}) end)
      assert_received {:mode, :collector}
    end

    defp export_span(name) do
      tracer = :opentelemetry.get_tracer(:appsignal_test)
      span_ctx = :otel_tracer.start_span(tracer, name, %{})
      :otel_span.end_span(span_ctx)
    end

    test "sends the spans it holds to the collector when stopped" do
      start(%{
        collector_endpoint: HTTPServer.url(""),
        name: "AppSignal test suite app",
        env: :test,
        push_api_key: "00000000-0000-0000-0000-000000000000",
        revision: "03bd9e",
        otp_app: :appsignal_test_app,
        service_name: "web",
        hostname: "app-1"
      })

      export_span("exported span")
      assert exports() == []

      OpenTelemetry.stop()

      exports = exports()
      assert spans(exports) == ["exported span"]

      assert %{
               "appsignal.config.name" => "AppSignal test suite app",
               "appsignal.config.environment" => "test",
               "appsignal.config.push_api_key" => "00000000-0000-0000-0000-000000000000",
               "appsignal.config.revision" => "03bd9e",
               "appsignal.config.app_path" => app_path,
               "appsignal.config.otp_app" => "appsignal_test_app",
               "appsignal.config.language_integration" => "elixir",
               "service.name" => "web",
               "host.name" => "app-1",
               "service.instance.id" => instance_id,
               "process.pid" => pid
             } = resource(exports)

      assert app_path == File.cwd!()

      assert instance_id =~
               ~r/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/

      assert pid == String.to_integer(System.pid())
    end

    test "leaves options that are not set out of the resource" do
      start(%{collector_endpoint: HTTPServer.url("/"), push_api_key: "key"})
      export_span("exported span")
      OpenTelemetry.stop()

      resource = resource(exports())
      {:ok, hostname} = :inet.gethostname()

      assert resource["service.name"] == "app"
      assert resource["host.name"] == List.to_string(hostname)

      for key <- ~w(name environment revision otp_app) do
        refute Map.has_key?(resource, "appsignal.config.#{key}")
      end
    end

    test "sends the spans through the proxy in http_proxy" do
      start(%{
        collector_endpoint: "http://collector.invalid:8099",
        http_proxy: HTTPServer.url(""),
        push_api_key: "key"
      })

      export_span("proxied span")
      OpenTelemetry.stop()

      until(fn -> assert spans(exports()) == ["proxied span"] end)
    end
  end
end
