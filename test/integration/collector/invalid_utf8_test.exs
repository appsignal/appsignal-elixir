if Appsignal.Dependencies.present?(:appsignal_opentelemetry) and
     Appsignal.Dependencies.present?(:plug_cowboy) do
  defmodule AppsignalTest.Integration.Collector.InvalidUTF8Test do
    use ExUnit.Case
    import AppsignalTest.Collector
    import AppsignalTest.OTLP
    alias AppsignalTest.{HTTPServer, Runner}

    @replaced "caf�"

    setup do
      start_supervised!(HTTPServer)
      :ok
    end

    test "replaces bytes that are not valid UTF-8 in what it sends to the collector" do
      {output, status} =
        Runner.run("invalid_utf8", %{"APPSIGNAL_COLLECTOR_ENDPOINT" => HTTPServer.url("")})

      assert status == 0, output
      assert output =~ "mode: collector"

      assert [_ | _] = exports = metric_exports()
      resource = resource(exports)

      for key <- [
            "appsignal.config.name",
            "appsignal.config.environment",
            "appsignal.config.revision",
            "service.name",
            "host.name"
          ] do
        assert resource[key] == {:string_value, @replaced}, key
      end

      for key <- [
            "appsignal.config.filter_attributes",
            "appsignal.config.filter_request_query_parameters",
            "appsignal.config.filter_request_payload",
            "appsignal.config.filter_function_parameters",
            "appsignal.config.filter_request_session_data",
            "appsignal.config.ignore_actions",
            "appsignal.config.ignore_errors",
            "appsignal.config.ignore_logs",
            "appsignal.config.ignore_namespaces"
          ] do
        assert resource[key] == {:array_value, [string_value: @replaced]}, key
      end

      assert resource["appsignal.config.request_headers"] ==
               {:array_value, [string_value: "accept", string_value: @replaced]}

      assert resource["appsignal.config.response_headers"] ==
               {:array_value, [string_value: "content-type", string_value: @replaced]}

      metrics = Map.new(metrics(exports))

      for name <- ["invalid_utf8_counter", "invalid_utf8_gauge", "invalid_utf8_distribution"] do
        assert {_type, %{data_points: [point]}} = metrics[name], name
        assert attributes(point) == %{@replaced => @replaced}, name
      end

      refute Enum.any?(Map.keys(metrics), &String.starts_with?(&1, "caf"))

      log_exports = log_exports()
      assert resource(log_exports)["appsignal.config.name"] == {:string_value, @replaced}

      records =
        Map.new(logs(log_exports), fn %{body: %{value: {:string_value, body}}} = record ->
          {body, attributes(record)}
        end)

      assert %{
               "appsignal.group" => @replaced,
               @replaced => @replaced,
               "nested" => %{
                 values: [%{key: @replaced, value: %{value: {:string_value, @replaced}}}]
               }
             } = records[@replaced]

      if Version.match?(System.version(), ">= 1.15.0") do
        assert %{"appsignal.group" => @replaced} = records["handler " <> @replaced]

        assert %{"appsignal.group" => @replaced} = records["handler iodata " <> @replaced]
      end
    end
  end
end
