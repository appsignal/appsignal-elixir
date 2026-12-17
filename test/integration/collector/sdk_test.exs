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
        Runner.run("sdk", %{
          "APPSIGNAL_COLLECTOR_ENDPOINT" => HTTPServer.url(""),
          "APPSIGNAL_FILTER_PARAMETERS" => "password,secret",
          "APPSIGNAL_FILTER_ATTRIBUTES" => "user.email",
          "APPSIGNAL_RESPONSE_HEADERS" => "content-type"
        })

      assert status == 0, output
      assert output =~ "mode: collector"
      assert output =~ "started: [:opentelemetry_exporter]"

      span_exports = span_exports()
      assert [%{name: "runner span"}] = spans(span_exports)

      assert %{
               "appsignal.config.name" => {:string_value, "AppSignal runner"},
               "appsignal.config.environment" => {:string_value, "test"},
               "appsignal.config.push_api_key" =>
                 {:string_value, "00000000-0000-0000-0000-000000000000"},
               "appsignal.config.language_integration" => {:string_value, @language_integration},
               "appsignal.config.filter_request_payload" =>
                 {:array_value, [{:string_value, "password"}, {:string_value, "secret"}]},
               "appsignal.config.filter_attributes" =>
                 {:array_value, [{:string_value, "user.email"}]},
               "appsignal.config.response_headers" =>
                 {:array_value, [{:string_value, "content-type"}]},
               "appsignal.config.ignore_actions" => {:array_value, []},
               "appsignal.config.request_headers" =>
                 {:array_value,
                  [
                    {:string_value, "accept"},
                    {:string_value, "accept-charset"},
                    {:string_value, "accept-encoding"},
                    {:string_value, "accept-language"},
                    {:string_value, "cache-control"},
                    {:string_value, "connection"},
                    {:string_value, "content-length"},
                    {:string_value, "range"}
                  ]},
               "appsignal.config.send_request_payload" => {:bool_value, true},
               "appsignal.config.send_request_session_data" => {:bool_value, true}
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
