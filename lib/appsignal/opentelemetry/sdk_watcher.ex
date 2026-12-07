defmodule Appsignal.OpenTelemetry.SDKWatcher do
  @moduledoc false
  use GenServer

  alias Appsignal.{IntegrationLogger, OpenTelemetry}

  # Started right after `OpenTelemetry.SDK`, so that it stops before it when
  # AppSignal stops, and only sees it stop when it gives up.
  def child_spec(_opts) do
    %{id: __MODULE__, start: {__MODULE__, :start_link, []}, restart: :transient}
  end

  def start_link do
    case Process.whereis(OpenTelemetry.SDK) do
      nil -> :ignore
      sdk -> GenServer.start_link(__MODULE__, sdk)
    end
  end

  @impl true
  def init(sdk) do
    Process.monitor(sdk)
    {:ok, sdk}
  end

  @impl true
  def handle_info({:DOWN, _ref, :process, sdk, reason}, sdk) do
    IntegrationLogger.error(
      "OpenTelemetry stopped: #{inspect(reason)}. It crashed too often to " <>
        "start it again. AppSignal drops the data it sends to the collector " <>
        "until it starts again or reloads its configuration.",
      stderr: true
    )

    {:stop, :normal, sdk}
  end
end
