defmodule Appsignal.OpenTelemetry.Keeper do
  @moduledoc false
  use GenServer

  alias Appsignal.{IntegrationLogger, OpenTelemetry}

  @timer Application.compile_env(:appsignal, :appsignal_keeper_timer, Process)
  @branches [OpenTelemetry.SDK]
  @first_delay 1_000
  @max_delay 300_000
  @stable_after 300_000

  @doc false
  def branches, do: @branches

  def start_link(_opts) do
    case OpenTelemetry.mode() do
      :collector -> GenServer.start_link(__MODULE__, @branches)
      :agent -> :ignore
    end
  end

  @impl true
  def init(branches) do
    {:ok, Map.new(branches, &{&1, keep(&1, %{delay: @first_delay, monitors: %{}, ref: nil})})}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, reason}, state) do
    case Enum.find(state, fn {_branch, kept} -> Map.has_key?(kept.monitors, ref) end) do
      nil ->
        {:noreply, state}

      {branch, kept} ->
        {process, monitors} = Map.pop(kept.monitors, ref)

        {:noreply,
         Map.put(state, branch, down(branch, process, reason, %{kept | monitors: monitors}))}
    end
  end

  # Starting OpenTelemetry calls the application controller, which before OTP
  # 29 answers no call while it stops AppSignal. AppSignal's supervisor answers
  # no call while it stops either, so a retry due then starts nothing.
  def handle_info({:retry, branch}, state) do
    _ = Supervisor.restart_child(Appsignal.Supervisor, branch)
    kept = Map.fetch!(state, branch)

    case Process.whereis(branch) do
      nil ->
        {:noreply, Map.put(state, branch, retry_later(branch, kept))}

      pid ->
        IntegrationLogger.info("OpenTelemetry started again.")
        kept = watch(branch, pid, kept)
        _ = @timer.send_after(self(), {:stable, branch, kept.ref}, @stable_after)
        {:noreply, Map.put(state, branch, kept)}
    end
  end

  def handle_info({:stable, branch, ref}, state) do
    case Map.fetch!(state, branch) do
      %{ref: ^ref} = kept -> {:noreply, Map.put(state, branch, %{kept | delay: @first_delay})}
      _kept -> {:noreply, state}
    end
  end

  defp keep(branch, kept) do
    case Process.whereis(branch) do
      nil -> retry_later(branch, kept)
      pid -> watch(branch, pid, kept)
    end
  end

  defp watch(branch, pid, kept) do
    ref = Process.monitor(pid)

    monitors =
      for {name, process} <- branch.watched(),
          into: %{ref => :branch},
          do: {Process.monitor(name), process}

    %{kept | monitors: monitors, ref: ref}
  end

  defp down(branch, :branch, reason, kept) do
    demonitor(kept.monitors)

    IntegrationLogger.error(
      "OpenTelemetry stopped: #{inspect(reason)}. AppSignal drops the data it " <>
        "sends to the collector until it starts again, in #{seconds(kept.delay)}.",
      stderr: true
    )

    retry_later(branch, kept)
  end

  # A supervisor stops its children before it stops itself, so the watched
  # processes of a branch that stops go down before the branch does.
  defp down(branch, process, reason, kept) do
    {branch_monitor, watched} = Map.split(kept.monitors, [kept.ref])
    demonitor(watched)

    if branch.running?() do
      demonitor(branch_monitor)

      IntegrationLogger.warn(
        "OpenTelemetry's #{process} stopped: #{inspect(reason)}. " <>
          "AppSignal restarts OpenTelemetry in #{seconds(kept.delay)}."
      )

      _ = Supervisor.terminate_child(Appsignal.Supervisor, branch)
      retry_later(branch, kept)
    else
      %{kept | monitors: branch_monitor}
    end
  end

  defp demonitor(monitors) do
    Enum.each(Map.keys(monitors), &Process.demonitor(&1, [:flush]))
  end

  defp retry_later(branch, kept) do
    _ = @timer.send_after(self(), {:retry, branch}, kept.delay)
    %{kept | delay: min(kept.delay * 2, @max_delay), monitors: %{}, ref: nil}
  end

  defp seconds(1_000), do: "1 second"
  defp seconds(delay), do: "#{div(delay, 1_000)} seconds"
end
