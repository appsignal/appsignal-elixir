defmodule Appsignal.OpenTelemetry.SDK do
  @moduledoc false
  use GenServer

  alias Appsignal.OpenTelemetry

  @opentelemetry [:opentelemetry_app]
  @compile {:no_warn_undefined, Enum.reject(@opentelemetry, &Code.ensure_loaded?/1)}

  # The SDK exports the spans it holds when it stops, which takes up to the
  # five seconds its own supervisors allow.
  def child_spec(_opts) do
    %{
      id: __MODULE__,
      start: {__MODULE__, :start_link, []},
      restart: :transient,
      shutdown: :infinity
    }
  end

  def start_link do
    case OpenTelemetry.mode() do
      :collector -> GenServer.start_link(__MODULE__, nil)
      :agent -> :ignore
    end
  end

  # The SDK restarts its own processes. When it stops on its own, it has given
  # up, and AppSignal uses the agent rather than restart it, so that a crashing
  # SDK cannot use up the restarts of AppSignal's supervisor.
  @impl true
  def init(nil) do
    Process.flag(:trap_exit, true)

    case :opentelemetry_app.start(:normal, []) do
      {:ok, sdk} ->
        {:ok, sdk}

      {:error, reason} ->
        OpenTelemetry.fall_back_from_sdk(:start, reason)
        :ignore
    end
  end

  @impl true
  def handle_info({:EXIT, sdk, reason}, sdk) do
    OpenTelemetry.fall_back_from_sdk(:stop, reason)
    {:stop, :normal, nil}
  end

  def handle_info(_message, sdk), do: {:noreply, sdk}

  @impl true
  def terminate(_reason, nil), do: :ok

  def terminate(_reason, sdk) do
    Supervisor.stop(sdk)
  end
end
