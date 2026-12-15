defmodule Appsignal.Reloader do
  @moduledoc false
  use GenServer

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, nil, name: __MODULE__)
  end

  @doc """
  Reloads AppSignal's configuration after the reloads requested before it,
  without waiting for it.
  """
  @spec reload() :: :ok
  def reload do
    GenServer.cast(__MODULE__, :reload)
  end

  @doc "Returns once the reloads requested before it have run."
  @spec await() :: :ok
  def await do
    GenServer.call(__MODULE__, :await, :infinity)
  end

  @impl true
  def init(nil), do: {:ok, nil}

  @impl true
  def handle_call(:await, _from, nil), do: {:reply, :ok, nil}

  @impl true
  def handle_cast(:reload, nil) do
    Appsignal.Nif.stop()
    _ = Appsignal.OpenTelemetry.restart(Appsignal.configure())
    Appsignal.configure_integrations()
    {:noreply, nil}
  end
end
