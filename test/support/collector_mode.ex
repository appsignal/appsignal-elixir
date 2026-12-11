defmodule AppsignalTest.CollectorMode do
  @moduledoc """
  Runs a test with AppSignal sending its data to a collector through
  OpenTelemetry, and reads back the metrics and log records it exported, from
  memory rather than over HTTP. Only works with the OpenTelemetry packages
  installed, through appsignal_opentelemetry.
  """

  import ExUnit.Assertions
  alias Appsignal.OpenTelemetry

  @opentelemetry [:opentelemetry_exporter_logs_service_pb, :otel_otlp_metrics, :otel_resource]
  @compile {:no_warn_undefined, Enum.reject(@opentelemetry, &Code.ensure_loaded?/1)}

  @doc """
  Starts OpenTelemetry in AppSignal's supervisor as AppSignal starts it for a
  collector, with exporters that send the spans, metrics and log records to
  the test process instead, where `metrics/0` and `logs/0` read them.
  AppSignal sends its data to the agent again when the test ends.
  """
  def start(config \\ %{}) do
    ExUnit.Callbacks.on_exit(fn -> OpenTelemetry.restart(%{}) end)

    assert OpenTelemetry.mode() == :agent
    assert sdk() == :undefined

    unless Process.whereis(Appsignal.Test.Nif),
      do: ExUnit.Callbacks.start_supervised!(Appsignal.Test.Nif)

    config =
      Map.merge(
        %{
          collector_endpoint: "http://localhost:1",
          push_api_key: "00000000-0000-0000-0000-000000000000"
        },
        config
      )

    exporters = [
      spans: {:otel_exporter_pid, self()},
      metrics: {:otel_metric_exporter_pid, {:otel_metric, self()}},
      logs: {__MODULE__.LogExporter, self()}
    ]

    AppsignalTest.Utils.capture_integration_log(fn ->
      send(self(), {:mode, OpenTelemetry.restart(config, exporters)})
    end)

    receive do
      {:mode, :collector} -> :ok
      {:mode, mode} -> raise "AppSignal started in #{mode} mode instead of collector mode"
    end
  end

  @doc """
  Stops OpenTelemetry as AppSignal stops it, which exports what it holds, and
  sends AppSignal's data to the agent.
  """
  def stop do
    :agent = OpenTelemetry.restart(%{})
    :ok
  end

  @doc """
  Exports the metrics held so far, and returns the ones with data points
  exported since the last call, including when OpenTelemetry stopped, by
  name, as `AppsignalTest.OTLP.metrics/1` reads them.
  """
  def metrics do
    Appsignal.Metrics.OpenTelemetry.flush()

    case :otel_otlp_metrics.to_proto(receive_metrics([]), :otel_resource.create([])) do
      :empty -> %{}
      request -> Map.new(AppsignalTest.OTLP.metrics([request]))
    end
  end

  defp receive_metrics(metrics) do
    receive do
      {:otel_metric, metric} -> receive_metrics([metric | metrics])
    after
      0 -> Enum.reverse(metrics)
    end
  end

  defmodule LogExporter do
    @moduledoc "A logs exporter that sends the log records to a process."

    def init(pid), do: {:ok, pid}

    def export(pid, records) do
      send(pid, {:otel_log_records, records})
      :ok
    end

    def stop(_pid), do: :ok
  end

  @doc """
  Exports the log lines held so far, and returns the records exported since
  the last call, including when OpenTelemetry stopped, oldest first, as
  `AppsignalTest.OTLP.logs/1` reads them from an OTLP export request.
  """
  def logs do
    Appsignal.Logs.OpenTelemetry.flush()
    request = %{resource_logs: [%{scope_logs: [%{log_records: receive_logs([])}]}]}

    request
    |> :opentelemetry_exporter_logs_service_pb.encode_msg(:export_logs_service_request)
    |> :opentelemetry_exporter_logs_service_pb.decode_msg(:export_logs_service_request)
    |> List.wrap()
    |> AppsignalTest.OTLP.logs()
  end

  defp receive_logs(records) do
    receive do
      {:otel_log_records, batch} -> receive_logs(records ++ batch)
    after
      0 -> records
    end
  end

  defp sdk do
    Appsignal.Supervisor
    |> Supervisor.which_children()
    |> List.keyfind(OpenTelemetry.SDK, 0)
    |> elem(1)
  end
end
