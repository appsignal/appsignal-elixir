defmodule Appsignal.Metrics.OpenTelemetry do
  @moduledoc false
  use GenServer

  @opentelemetry [:otel_meter_provider]
  @compile {:no_warn_undefined, Enum.reject(@opentelemetry, &Code.ensure_loaded?/1)}

  @doc "Exports the metrics held so far."
  @spec flush() :: :ok
  def flush do
    _ = :otel_meter_provider.force_flush()
    :ok
  catch
    :exit, _reason -> :ok
  end

  @doc """
  Starts the process that exports the metrics the metrics SDK holds when it
  stops, as the metric reader drops them when it stops itself.
  """
  def start_link(_opts) do
    GenServer.start_link(__MODULE__, nil, name: __MODULE__)
  end

  @impl true
  def init(nil) do
    Process.flag(:trap_exit, true)
    {:ok, nil}
  end

  @impl true
  def terminate(_reason, nil), do: flush()
end
