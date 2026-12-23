defmodule Appsignal.Logs.OpenTelemetry.Supervisor do
  @moduledoc false
  use Supervisor

  alias Appsignal.{IntegrationLogger, Logs, OpenTelemetry}

  @shutdown Application.compile_env(:appsignal, :appsignal_sdk_shutdown, 15_000)

  # This stops with `:shutdown` when its child stops, which a transient child
  # leaves stopped without counting it as a restart, for the keeper to start
  # again. The child exports the log lines it holds as it stops.
  def child_spec(_opts) do
    %{
      id: __MODULE__,
      start: {__MODULE__, :start_link, []},
      type: :supervisor,
      restart: :transient,
      shutdown: @shutdown
    }
  end

  # AppSignal's supervisor stops when a child fails to start, so this is left
  # stopped instead when it fails to start, for the keeper to start again.
  def start_link do
    case OpenTelemetry.mode() do
      :collector -> start_supervisor()
      :agent -> :ignore
    end
  end

  defp start_supervisor do
    case Supervisor.start_link(__MODULE__, nil, name: __MODULE__) do
      {:ok, supervisor} ->
        {:ok, supervisor}

      {:error, reason} ->
        IntegrationLogger.error(
          "#{name()} failed to start: #{inspect(reason)}. AppSignal drops the " <>
            "#{data()} it sends to the collector until it starts again.",
          stderr: true
        )

        :ignore
    end
  end

  @impl true
  def init(nil) do
    Supervisor.init([Logs.OpenTelemetry], strategy: :one_for_one, max_restarts: 0)
  end

  @doc false
  def name, do: "AppSignal's log line exporter"

  @doc false
  def data, do: "log lines"

  @doc false
  def watched, do: []

  @doc false
  def running?, do: true
end
