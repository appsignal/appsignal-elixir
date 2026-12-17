defmodule AppsignalTest.Chaos.Node do
  @moduledoc """
  What `AppsignalTest.Chaos.Peer` runs in the VM a chaos case boots: starts
  AppSignal as a release does, with every application permanent and every
  module of the loaded applications loaded, under `AppsignalTest.Chaos.Load`;
  injects faults; and measures the VM.

  It returns only plain data, which `:peer` sends back to the test.
  """

  alias AppsignalTest.Chaos.{Load, Recorder, Tree}

  @store :chaos_store
  @harness AppsignalTest.Chaos.Harness

  @doc """
  Starts the harness and then the test application, and returns the mode
  AppSignal chose. Options: `:log` (the recorder's log file), `:scale`
  (how many times shorter the keeper's waits are) and `:finch_url` (where the
  load sends requests through AppSignal's Finch, if anywhere).
  """
  def boot(opts) do
    if scale = opts[:scale],
      do: Application.put_env(:appsignal, :keeper_timer_scale, scale, persistent: true)

    Application.put_env(:appsignal_chaos, :finch_url, opts[:finch_url])
    Application.put_env(:logger, :default_handler, false, persistent: true)
    Application.put_env(:logger, :handle_sasl_reports, true, persistent: true)

    children = [
      %{id: @store, start: {Agent, :start_link, [&store/0]}},
      {Recorder, Keyword.fetch!(opts, :log)},
      Appsignal.Test.Nif,
      Appsignal.Test.Tracer,
      Appsignal.Test.Span,
      Appsignal.Test.Monitor,
      Load
    ]

    {:ok, harness} = Supervisor.start_link(children, strategy: :one_for_one, name: @harness)
    Process.unlink(harness)

    {:ok, _apps} = Application.ensure_all_started(:appsignal_test_app, :permanent)
    _ = :logger.remove_handler(:default)
    preload()
    Appsignal.OpenTelemetry.mode()
  end

  defp preload do
    for {app, _description, _vsn} <- Application.loaded_applications(),
        module <- Application.spec(app, :modules) || [],
        do: Code.ensure_loaded(module)

    :ok
  end

  defp store do
    :ets.new(@store, [:named_table, :public])
  end

  @doc "The processes in the trees `AppsignalTest.Chaos.Tree` walks, without their pids."
  def processes do
    Enum.map(Tree.processes(), &Map.delete(&1, :pid))
  end

  @doc "The pids of the processes the results compare before and after a fault."
  def pids do
    %{
      supervisor: pid(Process.whereis(Appsignal.Supervisor)),
      sdk: pid(Process.whereis(Appsignal.OpenTelemetry.SDK)),
      keeper: pid(child(Appsignal.OpenTelemetry.Keeper))
    }
  end

  defp pid(nil), do: nil
  defp pid(pid), do: inspect(pid)

  defp child(module) do
    with sup when is_pid(sup) <- Process.whereis(Appsignal.Supervisor),
         {:links, links} <- Process.info(sup, :links) do
      Enum.find(links, fn pid ->
        is_pid(pid) and initial_call(pid) == {module, :init, 1}
      end)
    else
      _ -> nil
    end
  end

  defp initial_call(pid) do
    case Process.info(pid, :dictionary) do
      {:dictionary, dictionary} -> dictionary[:"$initial_call"]
      nil -> nil
    end
  end

  @doc "Whether the `:appsignal` application runs, or `:unknown` when that cannot be asked."
  def appsignal_running do
    List.keymember?(:application.which_applications(5_000), :appsignal, 0)
  catch
    :exit, _reason -> :unknown
  end

  def resume_load, do: Load.resume()
  def load_stats, do: Load.stats()
  def recorder_stats, do: Recorder.stats()
  def log_time, do: Recorder.now()
  def now, do: System.monotonic_time(:millisecond)

  @doc """
  Starts the fault `spec` in a process of its own and returns at once.
  `fault_active/0` tells once the fault took effect, and `fault_result/0`
  returns what it did once it is done.
  """
  def start_fault(spec) do
    :ets.delete(@store, :fault)
    :ets.delete(@store, :fault_active)

    spawn(fn ->
      result =
        try do
          fault(spec)
        catch
          kind, reason -> %{error: "#{kind}: #{inspect(reason)}"}
        end

      active()
      :ets.insert(@store, {:fault, result})
    end)

    :ok
  end

  def fault_active, do: :ets.member(@store, :fault_active)

  def fault_result do
    case :ets.lookup(@store, :fault) do
      [{:fault, result}] -> result
      [] -> nil
    end
  end

  defp active, do: :ets.insert(@store, {:fault_active, true})

  defp fault(%{kind: kind, path: path} = spec) when kind in ["kill", "exit"] do
    reason = if kind == "kill", do: :kill, else: {:chaos, :injected}

    case Tree.whereis(path) do
      nil ->
        %{outcome: "not running"}

      pid ->
        ref = Process.monitor(pid)
        Process.exit(pid, reason)

        receive do
          {:DOWN, ^ref, :process, ^pid, _reason} -> %{outcome: "stopped"}
        after
          Map.get(spec, :survive_ms, 1_000) ->
            Process.demonitor(ref, [:flush])
            %{outcome: "ignored the exit signal"}
        end
    end
  end

  defp fault(%{kind: "message", path: path}) do
    case Tree.whereis(path) do
      nil ->
        %{outcome: "not running"}

      pid ->
        ref = Process.monitor(pid)
        send(pid, {:chaos, :unexpected})

        receive do
          {:DOWN, ^ref, :process, ^pid, reason} ->
            reason = reason |> inspect() |> String.slice(0, 200)
            %{outcome: "crashed on an unexpected message: #{reason}"}
        after
          1_000 ->
            Process.demonitor(ref, [:flush])
            %{outcome: "ignored an unexpected message"}
        end
    end
  end

  defp fault(%{kind: "kill_loop", path: path, interval_ms: interval, duration_ms: duration}) do
    deadline = System.monotonic_time(:millisecond) + duration
    kill_loop(path, interval, deadline, %{kills: 0, missing: 0})
  end

  defp fault(%{kind: kind, path: path, duration_ms: duration})
       when kind in ["suspend", "freeze"] do
    case Tree.whereis(path) do
      nil ->
        %{outcome: "not running"}

      pid ->
        suspended = suspend(kind, pid)
        active()
        Process.sleep(duration)
        %{outcome: "suspended", suspended: suspended, resumed: resume(kind, pid)}
    end
  end

  defp fault(%{kind: "exhaust", path: path, until: supervisor} = spec) do
    episodes = Map.get(spec, :episodes, 1)

    for episode <- 1..episodes do
      if episode > 1, do: Process.sleep(Map.get(spec, :gap_ms, 0))
      exhaust(path, supervisor)
    end
    |> then(&%{episodes: &1})
  end

  defp fault(%{kind: "pool_crashes", path: path, duration_ms: duration} = spec) do
    url = Application.fetch_env!(:appsignal_chaos, :finch_url)
    deadline = System.monotonic_time(:millisecond) + duration
    pool_crashes(path, url, Map.get(spec, :interval_ms, 100), deadline, %{kills: 0, requests: 0})
  end

  defp fault(%{kind: "remove_keylog"}) do
    file = System.fetch_env!("SSLKEYLOGFILE")
    File.rm_rf!(Path.dirname(file))
    %{outcome: "removed the directory of SSLKEYLOGFILE"}
  end

  defp fault(%{kind: "kill_n", path: path, times: times}) do
    kill_n(path, times, %{kills: 0, replaced: 0})
  end

  defp fault(%{kind: "restart_cycles", path: path, times: times}) do
    restart_cycles(path, times, %{restarts: 0, timeouts: 0})
  end

  defp exhaust(path, supervisor) do
    case Tree.whereis(supervisor) do
      nil ->
        %{outcome: "not running"}

      sup ->
        started = System.monotonic_time(:millisecond)
        kills = exhaust(path, sup, supervisor, 0)
        active()
        %{kills: kills, ms: System.monotonic_time(:millisecond) - started}
    end
  end

  defp exhaust(path, sup, supervisor, kills) do
    cond do
      Tree.whereis(supervisor) != sup or kills >= 100 ->
        kills

      pid = Tree.whereis(path) ->
        Process.exit(pid, :kill)
        until(fn -> Tree.whereis(path) not in [pid] or Tree.whereis(supervisor) != sup end, 5_000)
        exhaust(path, sup, supervisor, kills + 1)

      true ->
        until(fn -> Tree.whereis(path) != nil or Tree.whereis(supervisor) != sup end, 5_000)
        exhaust(path, sup, supervisor, kills)
    end
  end

  defp pool_crashes(path, url, interval, deadline, counts) do
    if System.monotonic_time(:millisecond) >= deadline do
      counts
    else
      spawn(fn -> Appsignal.Transmitter.request(:post, url) end)
      Process.sleep(interval)

      pools =
        for process <- Tree.processes(),
            List.starts_with?(process.path, path),
            process.type == :worker,
            do: process.pid

      Enum.each(pools, &Process.exit(&1, :kill))
      if pools != [], do: active()

      pool_crashes(path, url, interval, deadline, %{
        counts
        | kills: counts.kills + length(pools),
          requests: counts.requests + 1
      })
    end
  end

  defp kill_n(_path, 0, counts), do: counts

  defp kill_n(path, times, counts) do
    case Tree.whereis(path) do
      nil ->
        counts

      pid ->
        Process.exit(pid, :kill)
        active()
        replaced = until(fn -> replaced(path, pid) end, 5_000)

        counts = %{
          counts
          | kills: counts.kills + 1,
            replaced: counts.replaced + if(replaced, do: 1, else: 0)
        }

        if replaced, do: kill_n(path, times - 1, counts), else: counts
    end
  end

  defp restart_cycles(_path, 0, counts), do: counts

  defp restart_cycles(path, times, counts) do
    sdk = Process.whereis(Appsignal.OpenTelemetry.SDK)

    case Tree.whereis(path) do
      nil ->
        %{counts | timeouts: counts.timeouts + 1}

      pid ->
        Process.exit(pid, :kill)
        active()

        restarted =
          until(
            fn ->
              new = Process.whereis(Appsignal.OpenTelemetry.SDK)
              is_pid(new) and new != sdk and is_pid(Process.whereis(:otel_tracer_provider_global))
            end,
            30_000
          )

        if restarted do
          restart_cycles(path, times - 1, %{counts | restarts: counts.restarts + 1})
        else
          %{counts | timeouts: counts.timeouts + 1}
        end
    end
  end

  defp replaced(path, pid) do
    case Tree.whereis(path) do
      nil -> false
      ^pid -> false
      _new -> true
    end
  end

  defp until(fun, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    until_deadline(fun, deadline)
  end

  defp until_deadline(fun, deadline) do
    cond do
      fun.() ->
        true

      System.monotonic_time(:millisecond) >= deadline ->
        false

      true ->
        Process.sleep(10)
        until_deadline(fun, deadline)
    end
  end

  defp kill_loop(path, interval, deadline, counts) do
    if System.monotonic_time(:millisecond) >= deadline do
      counts
    else
      counts =
        case Tree.whereis(path) do
          nil ->
            %{counts | missing: counts.missing + 1}

          pid ->
            Process.exit(pid, :kill)
            %{counts | kills: counts.kills + 1}
        end

      active()
      Process.sleep(interval)
      kill_loop(path, interval, deadline, counts)
    end
  end

  defp suspend("suspend", pid) do
    :sys.suspend(pid, 5_000)
    true
  catch
    :exit, _reason -> false
  end

  defp suspend("freeze", pid), do: :erlang.suspend_process(pid)

  defp resume("suspend", pid) do
    :sys.resume(pid, 5_000)
    true
  catch
    :exit, _reason -> false
  end

  defp resume("freeze", pid) do
    :erlang.resume_process(pid)
  rescue
    ArgumentError -> false
  end

  @doc """
  Suspends `name` (a registered process) with `:sys.suspend/1`, to hold the
  calls made to it, and returns whether it did.
  """
  def suspend_named(name) do
    :sys.suspend(name, 5_000)
    true
  catch
    :exit, _reason -> false
  end

  def resume_named(name) do
    :sys.resume(name, 5_000)
    true
  catch
    :exit, _reason -> false
  end

  @doc "Kills the process at `path`, without waiting for it."
  def kill(path) do
    case Tree.whereis(path) do
      nil -> false
      pid -> Process.exit(pid, :kill)
    end
  end

  @doc """
  Stops the `:appsignal` application in a process of its own, as a release
  does when it shuts down, and waits up to `timeout` milliseconds for it.
  When it does not stop in time, it returns what the processes it waits on
  are doing.
  """
  def stop_appsignal(timeout) do
    start_stop()
    await_stop(timeout)
  end

  @doc "Starts stopping the `:appsignal` application, without waiting for it."
  def start_stop do
    :ets.delete(@store, :stop)
    started = System.monotonic_time(:millisecond)

    stopper =
      spawn(fn ->
        result = Application.stop(:appsignal)
        :ets.insert(@store, {:stop, inspect(result), System.monotonic_time(:millisecond)})
      end)

    :ets.insert(@store, {:stopper, stopper, started})
    :ok
  end

  @doc "Waits up to `timeout` milliseconds for the stop `start_stop/0` started."
  def await_stop(timeout) do
    [{:stopper, stopper, started}] = :ets.lookup(@store, :stopper)
    remaining = max(started + timeout - System.monotonic_time(:millisecond), 0)

    case wait(fn -> :ets.lookup(@store, :stop) end, remaining) do
      [{:stop, result, stopped}] ->
        %{outcome: "stopped", result: result, ms: stopped - started, stopped_at: stopped}

      [] ->
        %{outcome: "timeout", ms: timeout, blocked: blocked(stopper)}
    end
  end

  @doc """
  How long AppSignal's supervisor takes to answer a call, up to `timeout`
  milliseconds.
  """
  def supervisor_answers(timeout) do
    started = System.monotonic_time(:millisecond)
    task = Task.async(fn -> Supervisor.count_children(Appsignal.Supervisor) end)

    case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
      {:ok, _counts} -> %{answered: true, ms: System.monotonic_time(:millisecond) - started}
      _ -> %{answered: false, ms: timeout}
    end
  end

  @doc "How many messages the registered process `name` has queued."
  def queue_length(name) do
    case Process.whereis(name) do
      nil -> 0
      pid -> elem(Process.info(pid, :message_queue_len), 1)
    end
  end

  @doc "Reloads AppSignal's configuration and waits up to `timeout` milliseconds for it."
  def reload(timeout) do
    started = System.monotonic_time(:millisecond)
    Appsignal.Reloader.reload()
    task = Task.async(fn -> Appsignal.Reloader.await() end)

    case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
      {:ok, :ok} -> %{outcome: "reloaded", ms: System.monotonic_time(:millisecond) - started}
      _ -> %{outcome: "timeout", ms: timeout, blocked: blocked(nil)}
    end
  end

  defp wait(fun, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    wait_until(fun, deadline)
  end

  defp wait_until(fun, deadline) do
    case fun.() do
      [] ->
        if System.monotonic_time(:millisecond) >= deadline do
          []
        else
          Process.sleep(10)
          wait_until(fun, deadline)
        end

      found ->
        found
    end
  end

  defp blocked(stopper) do
    named = [
      {"stopping process", stopper},
      {"Appsignal.Supervisor", Process.whereis(Appsignal.Supervisor)},
      {"keeper", child(Appsignal.OpenTelemetry.Keeper)},
      {"Appsignal.OpenTelemetry.SDK", Process.whereis(Appsignal.OpenTelemetry.SDK)},
      {"Appsignal.Reloader", Process.whereis(Appsignal.Reloader)},
      {":application_controller", Process.whereis(:application_controller)}
    ]

    for {name, pid} <- named, is_pid(pid), info = where(pid), do: "#{name}: #{info}"
  end

  defp where(pid) do
    case Process.info(pid, [:current_stacktrace, :status]) do
      nil ->
        nil

      [current_stacktrace: stack, status: status] ->
        frames =
          stack
          |> Enum.take(3)
          |> Enum.map_join(" < ", fn {m, f, a, _location} ->
            "#{inspect(m)}.#{f}/#{if is_list(a), do: length(a), else: a}"
          end)

        "#{status} in #{frames}"
    end
  end

  @doc """
  Pauses the load until its calls returned, collects the garbage of every
  process and counts what a leak would grow. The harness's own memory is
  given apart, to subtract.
  """
  def measure do
    :ok = Load.pause()
    idle = wait_idle(System.monotonic_time(:millisecond) + 2_000)
    Enum.each(Process.list(), &:erlang.garbage_collect/1)
    %{count: terms, memory: term_memory} = :persistent_term.info()

    snapshot = %{
      processes: :erlang.system_info(:process_count),
      ets_tables: length(:ets.all()),
      atoms: :erlang.system_info(:atom_count),
      persistent_terms: terms,
      persistent_term_keys: persistent_term_keys(),
      named_ets_tables: named_ets_tables(),
      httpc_profiles: httpc_profiles(),
      persistent_term_bytes: term_memory,
      monitors: monitors(),
      memory_bytes: :erlang.memory(:total),
      harness_bytes: harness_memory(),
      runtime_ms: elem(:erlang.statistics(:runtime), 0),
      garbage_collections: elem(:erlang.statistics(:garbage_collection), 0),
      load_inflight: idle
    }

    :ok = Load.resume()
    snapshot
  end

  defp wait_idle(deadline) do
    %{inflight: inflight} = Load.stats()

    if inflight == 0 or System.monotonic_time(:millisecond) >= deadline do
      inflight
    else
      Process.sleep(10)
      wait_idle(deadline)
    end
  end

  defp persistent_term_keys do
    for {key, _value} <- :persistent_term.get(), do: key |> inspect() |> String.slice(0, 120)
  end

  defp httpc_profiles do
    Enum.count(Process.registered(), &String.starts_with?(Atom.to_string(&1), "httpc_otel_"))
  end

  defp named_ets_tables do
    for table <- :ets.all() do
      name = :ets.info(table, :name)
      owner = :ets.info(table, :owner)

      owner =
        case owner && Process.info(owner, :registered_name) do
          {:registered_name, registered} when is_atom(registered) -> inspect(registered)
          _ -> "unnamed"
        end

      "#{inspect(name)} (#{owner})"
    end
  end

  defp monitors do
    Process.list()
    |> Enum.map(fn pid ->
      case Process.info(pid, :monitors) do
        {:monitors, monitors} -> length(monitors)
        nil -> 0
      end
    end)
    |> Enum.sum()
  end

  defp harness_memory do
    pids =
      case Process.whereis(@harness) do
        nil -> []
        harness -> [harness | for({_, pid, _, _} <- Supervisor.which_children(harness), do: pid)]
      end

    pids = [Recorder.device() | pids]

    processes =
      pids
      |> Enum.filter(&is_pid/1)
      |> Enum.map(fn pid ->
        case Process.info(pid, :memory) do
          {:memory, bytes} -> bytes
          nil -> 0
        end
      end)
      |> Enum.sum()

    processes + :ets.info(@store, :memory) * :erlang.system_info(:wordsize)
  end
end
