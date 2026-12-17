defmodule AppsignalTest.Chaos.Case do
  @moduledoc """
  Runs one chaos case: boots a VM with AppSignal under load and a fake
  collector, waits for data to reach the collector, injects the case's fault,
  and records what follows as a map of plain data.

  A case is a map with an `:id`, a `:fault`, a `:mode` (`"collector"` or
  `"agent"`), an optional `:target` (a process from `AppsignalTest.Chaos.Tree`)
  an optional `:scale`, which overrides the run's, an optional `:finch`
  (`"http"` to send the load's requests through AppSignal's Finch to the
  collector too, `"https"` to send them to a port that refuses connections) and an optional
  `:keylog` (`"writable"` or `"missing"`, to set `SSLKEYLOGFILE` to a file in
  a directory that exists or not). A fault's `:kind` is one of:

    * `"kill"`, `"exit"` (an abnormal reason other than `:kill`), `"message"`
      (a message the process does not expect), `"kill_loop"`
      (every `:interval_ms` for `:duration_ms`), `"kill_n"` (`:times` times,
      each time once the supervisor replaced it), `"suspend"` (`:sys.suspend/1`
      for `:duration_ms`), `"freeze"` (`:erlang.suspend_process/1`) and
      `"restart_cycles"` (kill, then wait until OpenTelemetry runs again,
      `:times` times), on the target;
    * `"collector"`, which breaks the collector (`:mode` is `"down"`, `"500"`,
      `"slow"` or `"blackhole"`) for `:duration_ms`;
    * `"reload"`, which reloads AppSignal's configuration;
    * `"idle"`, which injects nothing for `:duration_ms`, to compare with;
    * `"sequence"`, which injects each of its `:steps` in turn;
    * `"exhaust"`, which kills the process at `:path` each time it was
      replaced until the supervisor at `:until` gives up, `:episodes` times,
      `:gap_ms` apart;
    * `"pool_crashes"`, which sends a request through AppSignal's Finch and
      kills every worker under `:path`, every `:interval_ms` for
      `:duration_ms`;
    * `"remove_keylog"`, which removes the directory of `SSLKEYLOGFILE`;
    * `"during"`, which starts the fault `:inner` and, once it took effect,
      does `:then`: `"stop"`, `"reload"` or `%{kill: path}`;
    * `"stop_mid_restart"`, which holds the application controller, stops
      AppSignal, kills the process at `:path` so that OpenTelemetry restarts,
      and lets the controller go once that restart waits on it;
    * `"hold_controller"`, which holds the application controller for
      `:duration_ms` while OpenTelemetry restarts after the process at `:path`
      was killed.
  """

  alias AppsignalTest.Chaos
  alias AppsignalTest.Chaos.{Collector, Logs, Node, Peer}

  def run(spec, opts) do
    started = System.monotonic_time(:millisecond)
    collector = Collector.start()
    log = Path.join([opts.out, "logs", "#{slug(spec.id)}.log"])
    scale = Map.get(spec, :scale, opts.scale)

    result = %{
      id: spec.id,
      group: spec[:group],
      target: spec[:target],
      fault: spec.fault,
      mode: spec.mode,
      scale: scale,
      settings:
        Map.take(opts, [
          :loop_ms,
          :interval_ms,
          :suspend_ms,
          :collector_fault_ms,
          :recovery_ms,
          :stop_ms
        ]),
      otp: AppsignalTest.Chaos.otp(),
      elixir: System.version()
    }

    result =
      try do
        boot = [log: log, scale: scale, finch_url: finch_url(spec, collector)]
        {peer, ref, mode} = Peer.start(env(spec, collector, opts), boot)

        try do
          ctx = %{peer: peer, ref: ref, collector: collector, opts: opts}

          result
          |> Map.put(:booted_mode, if(is_atom(mode), do: mode, else: inspect(mode)))
          |> then(&if(is_atom(mode), do: observe(spec, ctx, &1), else: boot_failed(&1, ctx)))
        after
          Peer.stop(peer)
        end
      rescue
        error -> Map.put(result, :error, Exception.format(:error, error, __STACKTRACE__))
      catch
        kind, reason -> Map.put(result, :error, Exception.format(kind, reason, __STACKTRACE__))
      after
        Collector.stop(collector)
      end

    result
    |> Map.put(:logs, Logs.summarize(log, since(result[:log_since])))
    |> Map.put(:supervisor_reports, Logs.matching(log, ~r/of Supervisor Appsignal.Supervisor /))
    |> Map.put(:duration_ms, System.monotonic_time(:millisecond) - started)
  end

  defp since(ms) when is_integer(ms), do: ms
  defp since(_unknown), do: 0

  defp boot_failed(result, ctx) do
    Map.merge(result, %{
      boot_failed: true,
      node_alive: Peer.alive?(ctx.peer),
      node_down: unless(Peer.alive?(ctx.peer), do: down_reason(ctx))
    })
  end

  defp finch_url(%{finch: "http"}, collector), do: Collector.url(collector) <> "/finch"
  defp finch_url(%{finch: "https"}, _collector), do: Collector.refused_url("https") <> "/finch"
  defp finch_url(_spec, _collector), do: nil

  defp env(spec, collector, opts) do
    spec
    |> mode_env(collector)
    |> Map.merge(keylog_env(spec, opts))
  end

  defp mode_env(%{mode: "agent"}, _collector), do: %{}

  defp mode_env(%{mode: "collector"}, collector) do
    %{
      "APPSIGNAL_COLLECTOR_ENDPOINT" => Collector.url(collector),
      "OTEL_BSP_SCHEDULE_DELAY_MILLIS" => "200"
    }
  end

  defp keylog_env(%{keylog: keylog} = spec, opts) do
    dir = Path.expand(Path.join([opts.out, "keylog", slug(spec.id)]))
    File.rm_rf!(dir)
    if keylog == "writable", do: File.mkdir_p!(dir)
    %{"SSLKEYLOGFILE" => Path.join(dir, "keys.log")}
  end

  defp keylog_env(_spec, _opts), do: %{}

  defp observe(spec, ctx, result) do
    collector? = spec.mode == "collector"
    :ok = call(ctx, :resume_load, [])
    baseline = if collector?, do: await_data(ctx, 30_000)
    before = call(ctx, :measure, [])
    pids_before = call(ctx, :pids, [])
    recorder_before = call(ctx, :recorder_stats, [])
    log_since = call(ctx, :log_time, [])

    fault_started = System.monotonic_time(:millisecond)
    injected = inject(spec.fault, spec[:target], ctx, ctx.opts)
    fault_ms = System.monotonic_time(:millisecond) - fault_started

    alive = Peer.alive?(ctx.peer)

    result =
      Map.merge(result, %{
        baseline_data_ms: baseline,
        fault_result: injected[:result],
        fault_ms: fault_ms,
        reload: injected[:reload],
        node_alive_after_fault: alive,
        pids_before: pids_before,
        resources_before: before,
        recorder_before: recorder_before,
        log_since: log_since
      })

    if alive do
      after_fault(spec, ctx, result, injected, collector?)
    else
      Map.merge(result, %{node_alive: false, node_down: down_reason(ctx), stop: injected[:stop]})
    end
  end

  defp after_fault(_spec, ctx, result, injected, collector?) do
    running = call(ctx, :appsignal_running, [])
    pids_after = call(ctx, :pids, [])
    stopped? = injected[:stop] != nil

    recovery =
      if collector? and not stopped? and running == true,
        do: await_data(ctx, ctx.opts.recovery_ms)

    resources_after = unless stopped?, do: call(ctx, :measure, [])
    recorder_after = call(ctx, :recorder_stats, [])
    load = call(ctx, :load_stats, [])
    collector_counts = Collector.counts(ctx.collector)

    stop =
      injected[:stop] || call(ctx, :stop_appsignal, [ctx.opts.stop_ms], ctx.opts.stop_ms + 10_000)

    alive = Peer.alive?(ctx.peer)

    Map.merge(result, %{
      appsignal_running_after_fault: running,
      stopped_during_fault: stopped?,
      pids_after: pids_after,
      recovery_data_ms: recovery,
      resources_after: resources_after,
      recorder_after: recorder_after,
      load: load,
      collector: collector_counts,
      stop: stop,
      node_alive: alive,
      node_down: unless(alive, do: down_reason(ctx)),
      sdk_starts: starts(recorder_before(result), recorder_after)
    })
  end

  defp recorder_before(result), do: result.recorder_before

  defp starts(%{sdk_starts: before} = b, %{sdk_starts: later} = a) do
    %{
      sdk_starts: later - before,
      sdk_ignored: a.sdk_ignored - b.sdk_ignored,
      otel_starts: a.otel_starts - b.otel_starts,
      otel_start_ms: Enum.drop(a.otel_start_ms, length(b.otel_start_ms)),
      persistent_term_puts: a.persistent_term_puts - b.persistent_term_puts,
      persistent_term_erases: a.persistent_term_erases - b.persistent_term_erases
    }
  end

  defp starts(_before, _after), do: nil

  @doc false
  def inject(%{kind: kind} = fault, target, ctx, opts)
      when kind in [
             "kill",
             "exit",
             "message",
             "kill_loop",
             "suspend",
             "freeze",
             "kill_n",
             "restart_cycles",
             "exhaust",
             "pool_crashes",
             "remove_keylog"
           ] do
    :ok = call(ctx, :start_fault, [process_fault(fault, target, opts)])
    %{result: await_fault(ctx, opts)}
  end

  def inject(%{kind: "collector", mode: mode} = fault, _target, ctx, opts) do
    Collector.set(ctx.collector, collector_mode(mode))
    Process.sleep(Map.get(fault, :duration_ms, opts.collector_fault_ms))
    Collector.set(ctx.collector, :ok)
    %{result: %{outcome: "collector #{mode}"}}
  end

  def inject(%{kind: "idle", duration_ms: duration}, _target, _ctx, _opts) do
    Process.sleep(duration)
    %{result: %{outcome: "no fault"}}
  end

  def inject(%{kind: "sequence", steps: steps}, target, ctx, opts) do
    %{
      result: %{
        outcome: "sequence",
        steps: Enum.map(steps, &inject(&1, target, ctx, opts)[:result])
      }
    }
  end

  def inject(%{kind: "reload"}, _target, ctx, opts) do
    %{reload: call(ctx, :reload, [opts.stop_ms], opts.stop_ms + 10_000)}
  end

  def inject(%{kind: "during", inner: inner, then: action}, target, ctx, opts) do
    finish = start_inner(inner, target, ctx, opts)
    outcome = act(action, ctx, opts)
    Map.merge(%{result: finish.()}, outcome)
  end

  def inject(%{kind: "stop_mid_restart", path: path}, _target, ctx, opts) do
    starts = call(ctx, :recorder_stats, []).sdk_starts
    true = call(ctx, :suspend_named, [:application_controller])
    :ok = call(ctx, :start_stop, [])
    Chaos.until(fn -> call(ctx, :queue_length, [:application_controller]) >= 1 end, 5_000)
    call(ctx, :kill, [path])

    restarting =
      Chaos.until(fn -> call(ctx, :recorder_stats, []).sdk_starts > starts end, 10_000)

    held =
      Chaos.until(fn -> call(ctx, :queue_length, [:application_controller]) >= 2 end, 10_000)

    call(ctx, :resume_named, [:application_controller])
    resumed = call(ctx, :now, [])
    stop = call(ctx, :await_stop, [opts.stop_ms], opts.stop_ms + 10_000)

    stop =
      case stop do
        %{stopped_at: stopped} -> Map.put(stop, :ms_after_release, stopped - resumed)
        stop -> stop
      end

    %{
      result: %{
        outcome: "stopped while restarting",
        restarting: restarting != :timeout,
        start_waited_on_controller: held != :timeout
      },
      stop: stop
    }
  end

  def inject(%{kind: "hold_controller", path: path, duration_ms: duration}, _target, ctx, _opts) do
    %{sdk_starts: starts} = call(ctx, :recorder_stats, [])
    true = call(ctx, :suspend_named, [:application_controller])
    call(ctx, :kill, [path])

    restarting =
      Chaos.until(fn -> call(ctx, :recorder_stats, []).sdk_starts > starts end, 10_000)

    answers = call(ctx, :supervisor_answers, [2_000])
    Process.sleep(duration)
    resumed = call(ctx, :resume_named, [:application_controller])

    %{
      result: %{
        outcome: "controller held",
        restarting: restarting != :timeout,
        supervisor_while_held: answers,
        resumed: resumed
      }
    }
  end

  defp start_inner(%{kind: "collector", mode: mode} = inner, _target, ctx, opts) do
    Collector.set(ctx.collector, collector_mode(mode))
    duration = Map.get(inner, :duration_ms, opts.collector_fault_ms)
    started = System.monotonic_time(:millisecond)

    fn ->
      remaining = started + duration - System.monotonic_time(:millisecond)
      if remaining > 0, do: Process.sleep(remaining)
      Collector.set(ctx.collector, :ok)
      %{outcome: "collector #{mode}"}
    end
  end

  defp start_inner(inner, target, ctx, opts) do
    :ok = call(ctx, :start_fault, [process_fault(inner, target, opts)])
    Chaos.until(fn -> call(ctx, :fault_active, []) == true end, 30_000)
    fn -> await_fault(ctx, opts) end
  end

  defp act("stop", ctx, opts) do
    %{stop: call(ctx, :stop_appsignal, [opts.stop_ms], opts.stop_ms + 10_000)}
  end

  defp act("reload", ctx, opts) do
    %{reload: call(ctx, :reload, [opts.stop_ms], opts.stop_ms + 10_000)}
  end

  defp act(%{kill: path}, ctx, _opts) do
    %{killed: call(ctx, :kill, [path])}
  end

  defp process_fault(fault, target, opts) do
    fault
    |> Map.put_new(:path, target && target.path)
    |> Map.put_new(:interval_ms, opts.interval_ms)
    |> Map.put_new(:duration_ms, duration(fault.kind, opts))
  end

  defp duration("kill_loop", opts), do: opts.loop_ms
  defp duration(kind, opts) when kind in ["suspend", "freeze"], do: opts.suspend_ms
  defp duration(_kind, _opts), do: 0

  defp await_fault(ctx, opts) do
    timeout = opts.loop_ms + opts.suspend_ms + 120_000

    case Chaos.until(
           fn -> not Process.alive?(ctx.peer) or call(ctx, :fault_result, []) != nil end,
           timeout
         ) do
      {:ok, _ms} -> if Process.alive?(ctx.peer), do: call(ctx, :fault_result, [])
      :timeout -> %{outcome: "fault did not finish"}
    end
  end

  defp collector_mode("down"), do: :down
  defp collector_mode("500"), do: {:status, 500}
  defp collector_mode("slow"), do: {:slow, 5_000}
  defp collector_mode("blackhole"), do: {:slow, 120_000}

  defp await_data(ctx, timeout) do
    case call(ctx, :load_stats, []) do
      %{seq: seq} ->
        case Chaos.until(fn -> Collector.max_seq(ctx.collector) > seq end, timeout) do
          {:ok, ms} -> ms
          :timeout -> nil
        end

      _error ->
        nil
    end
  end

  defp down_reason(ctx) do
    receive do
      {:DOWN, ref, :process, _pid, reason} when ref == ctx.ref -> inspect(reason)
    after
      5_000 -> "the VM no longer answers"
    end
  end

  defp call(ctx, function, args, timeout \\ 30_000) do
    case Peer.call(ctx.peer, Node, function, args, timeout) do
      {:error, reason} -> %{error: inspect(reason)}
      result -> result
    end
  end

  @doc "The file name for a case id."
  def slug(id) do
    id
    |> String.replace(~r/[^A-Za-z0-9._-]+/, "-")
    |> String.trim("-")
    |> String.slice(0, 150)
  end
end
