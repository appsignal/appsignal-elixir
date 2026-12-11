if Appsignal.Dependencies.present?(:appsignal_opentelemetry) and
     Appsignal.Dependencies.present?(:plug_cowboy) do
  defmodule AppsignalTest.Integration.Collector.LogsTest do
    use ExUnit.Case
    import AppsignalTest.Collector
    import AppsignalTest.OTLP
    alias AppsignalTest.{HTTPServer, Runner}

    setup do
      start_supervised!(HTTPServer)
      :ok
    end

    test "sends the log lines it holds to the collector when the VM stops" do
      {output, status} =
        Runner.run("logs", %{"APPSIGNAL_COLLECTOR_ENDPOINT" => HTTPServer.url("")})

      assert status == 0, output
      assert output =~ "mode: collector"

      log_exports = log_exports()

      assert [
               %{
                 severity_number: :SEVERITY_NUMBER_INFO,
                 severity_text: "INFO",
                 body: %{value: {:string_value, "runner line"}}
               } = record
             ] = logs(log_exports)

      assert attributes(record) == %{
               "tag" => "value",
               "appsignal.group" => "runner",
               "appsignal.format" => "autodetect"
             }

      assert %{
               "appsignal.config.name" => {:string_value, "AppSignal runner"},
               "appsignal.config.environment" => {:string_value, "test"},
               "appsignal.config.push_api_key" =>
                 {:string_value, "00000000-0000-0000-0000-000000000000"}
             } = resource(log_exports)
    end
  end
end
