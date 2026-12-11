defmodule Appsignal.OpenTelemetry.Keeper do
  @moduledoc false
  use GenServer

  alias Appsignal.{IntegrationLogger, OpenTelemetry}

  @timer Application.compile_env(:appsignal, :appsignal_keeper_timer, Process)
  @first_delay 1_000
  @max_delay 300_000
  @stable_after 300_000

  def child_spec(branch) do
    %{id: {__MODULE__, branch}, start: {__MODULE__, :start_link, [branch]}}
  end

  def start_link(branch) do
    case OpenTelemetry.mode() do
      :collector -> GenServer.start_link(__MODULE__, branch)
      :agent -> :ignore
    end
  end

  @impl true
  def init(branch) do
    state = %{branch: branch, delay: @first_delay, ref: nil}

    case Process.whereis(branch) do
      nil -> {:ok, retry_later(state)}
      pid -> {:ok, %{state | ref: Process.monitor(pid)}}
    end
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, reason}, %{ref: ref} = state) do
    IntegrationLogger.error(
      "OpenTelemetry stopped: #{inspect(reason)}. AppSignal drops the data it " <>
        "sends to the collector until it starts again, in #{seconds(state.delay)}.",
      stderr: true
    )

    {:noreply, retry_later(state)}
  end

  # Starting OpenTelemetry calls the application controller, which before OTP
  # 29 answers no call while it stops AppSignal. AppSignal's supervisor answers
  # no call while it stops either, so a retry due then starts nothing.
  def handle_info(:retry, state) do
    _ = Supervisor.restart_child(Appsignal.Supervisor, state.branch)

    case Process.whereis(state.branch) do
      nil ->
        {:noreply, retry_later(state)}

      pid ->
        IntegrationLogger.info("OpenTelemetry started again.")
        ref = Process.monitor(pid)
        @timer.send_after(self(), {:stable, ref}, @stable_after)
        {:noreply, %{state | ref: ref}}
    end
  end

  def handle_info({:stable, ref}, %{ref: ref} = state) do
    {:noreply, %{state | delay: @first_delay}}
  end

  def handle_info({:stable, _ref}, state), do: {:noreply, state}

  defp retry_later(state) do
    @timer.send_after(self(), :retry, state.delay)
    %{state | ref: nil, delay: min(state.delay * 2, @max_delay)}
  end

  defp seconds(1_000), do: "1 second"
  defp seconds(delay), do: "#{div(delay, 1_000)} seconds"
end
