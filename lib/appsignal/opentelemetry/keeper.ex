defmodule Appsignal.OpenTelemetry.Keeper do
  @moduledoc false
  use GenServer

  alias Appsignal.{IntegrationLogger, Logs, OpenTelemetry}

  @timer Application.compile_env(:appsignal, :appsignal_keeper_timer, Process)
  @branches [OpenTelemetry.SDK, Logs.OpenTelemetry.Supervisor]
  @max_delay 300_000
  @step_down_after 300

  @doc false
  def branches, do: @branches

  # AppSignal's supervisor kills a branch that does not stop within the
  # shutdown time in its child spec, which runs none of the branch's code.
  @doc false
  def monitor(branch), do: {branch, Process.monitor(branch)}

  @doc false
  def warn_if_killed({branch, ref}) do
    receive do
      {:DOWN, ^ref, :process, _pid, :killed} ->
        %{shutdown: shutdown} = Supervisor.child_spec(branch, [])

        IntegrationLogger.warn(
          "#{branch.name()} did not stop within #{div(shutdown, 1_000)} seconds, " <>
            "so AppSignal stopped it without sending the #{branch.data()} it " <>
            "still held."
        )

      {:DOWN, ^ref, :process, _pid, _reason} ->
        :ok
    after
      0 -> Process.demonitor(ref, [:flush])
    end

    :ok
  end

  @doc false
  def stop_branch(branch) do
    monitor = monitor(branch)
    _ = Supervisor.terminate_child(Appsignal.Supervisor, branch)
    warn_if_killed(monitor)
  end

  def start_link(_opts) do
    case OpenTelemetry.mode() do
      :collector -> GenServer.start_link(__MODULE__, @branches)
      :agent -> :ignore
    end
  end

  @impl true
  def init(branches) do
    {:ok, Map.new(branches, &{&1, keep(&1, %{delay: 0, monitors: %{}, ref: nil})})}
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
        IntegrationLogger.info("#{branch.name()} started again.")
        {:noreply, Map.put(state, branch, watch(branch, pid, kept))}
    end
  end

  def handle_info({:step_down, branch, ref}, state) do
    case Map.fetch!(state, branch) do
      %{ref: ^ref} = kept ->
        delay = div(kept.delay, 2_000) * 1_000
        step_down_later(branch, ref, delay)
        {:noreply, Map.put(state, branch, %{kept | delay: delay})}

      _kept ->
        {:noreply, state}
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

    step_down_later(branch, ref, kept.delay)
    %{kept | monitors: monitors, ref: ref}
  end

  defp down(branch, :branch, reason, kept) do
    demonitor(kept.monitors)

    IntegrationLogger.error(
      "#{branch.name()} stopped: #{inspect(reason)}. AppSignal drops the " <>
        "#{branch.data()} it sends to the collector until it starts " <>
        "again#{in_seconds(kept.delay)}.",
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
        "#{branch.name()}'s #{process} stopped: #{inspect(reason)}. " <>
          "AppSignal restarts #{branch.name()}#{in_seconds(kept.delay)}."
      )

      stop_branch(branch)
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
    delay = kept.delay |> Kernel.*(2) |> max(1_000) |> min(@max_delay)
    %{kept | delay: delay, monitors: %{}, ref: nil}
  end

  defp step_down_later(_branch, _ref, 0), do: :ok

  defp step_down_later(branch, ref, delay) do
    _ = @timer.send_after(self(), {:step_down, branch, ref}, delay * @step_down_after)
    :ok
  end

  defp in_seconds(0), do: ""
  defp in_seconds(1_000), do: " in 1 second"
  defp in_seconds(delay), do: " in #{div(delay, 1_000)} seconds"
end
