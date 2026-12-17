defmodule AppsignalTest.Chaos.PropertiesTest do
  use ExUnit.Case
  use ExUnitProperties

  alias AppsignalTest.Chaos
  alias AppsignalTest.Chaos.{Case, Collector, Node, Peer}

  @moduletag :chaos
  @moduletag timeout: :infinity

  @scale 100
  @sdk ["Appsignal.Supervisor", "Appsignal.OpenTelemetry.SDK"]
  @keeper ["Appsignal.Supervisor", "Appsignal.OpenTelemetry.Keeper"]
  @data_ms 15_000
  @stop_ms 10_000
  @slack %{processes: 5, ets_tables: 4, atoms: 100, persistent_terms: 20}

  setup_all do
    opts = Chaos.options()
    File.mkdir_p!(opts.out)
    collector = Collector.start()

    {peer, _ref, :collector} =
      Peer.start(%{"APPSIGNAL_COLLECTOR_ENDPOINT" => Collector.url(collector)},
        log: Path.join([opts.out, "logs", "properties-discovery.log"])
      )

    processes = Peer.call(peer, Node, :processes, [])
    Peer.stop(peer)
    Collector.stop(collector)

    opentelemetry =
      for %{path: path} <- processes, List.starts_with?(path, @sdk), path != @sdk, do: path

    %{opts: opts, opentelemetry: opentelemetry, suspendable: [@keeper, @sdk | opentelemetry]}
  end

  property "AppSignal keeps its promises after any sequence of faults", context do
    runs = String.to_integer(System.get_env("CHAOS_RUNS", "25"))
    file = Path.join(context.opts.out, "properties-otp#{System.otp_release()}.jsonl")
    started = System.system_time(:second)

    try do
      check all(
              steps <- list_of(step(context), min_length: 1, max_length: 6),
              max_runs: runs,
              max_shrinking_steps: 50
            ) do
        violations = run(steps, context.opts)

        if violations != [] do
          line = %{started: started, steps: steps, violations: violations}
          File.write!(file, Jason.encode!(line) <> "\n", [:append])
        end

        assert violations == []
      end

      summarize(context.opts, started, runs, true)
    rescue
      error ->
        summarize(context.opts, started, runs, false)
        reraise error, __STACKTRACE__
    end
  end

  defp summarize(opts, started, runs, passed) do
    path = Path.join(opts.out, "properties-summary-otp#{System.otp_release()}.json")
    File.write!(path, Jason.encode!(%{started: started, runs: runs, passed: passed}))
  end

  defp step(context) do
    one_of([
      map(member_of(context.opentelemetry), &%{kind: "kill", path: &1}),
      map({member_of(context.suspendable), integer(200..3_000)}, fn {path, ms} ->
        %{kind: "suspend", path: path, duration_ms: ms}
      end),
      map({member_of(["down", "500", "slow"]), integer(500..3_000)}, fn {mode, ms} ->
        %{kind: "collector", mode: mode, duration_ms: ms}
      end),
      constant(%{kind: "reload"}),
      map(integer(0..1_500), &%{kind: "idle", duration_ms: &1})
    ])
  end

  defp run(steps, opts) do
    collector = Collector.start()
    log = Path.join([opts.out, "logs", "properties.log"])

    {peer, ref, :collector} =
      Peer.start(
        %{
          "APPSIGNAL_COLLECTOR_ENDPOINT" => Collector.url(collector),
          "OTEL_BSP_SCHEDULE_DELAY_MILLIS" => "200"
        },
        log: log,
        scale: @scale
      )

    ctx = %{peer: peer, ref: ref, collector: collector, opts: opts}

    try do
      :ok = Peer.call(peer, Node, :resume_load, [])
      {:ok, _ms} = await_data(ctx, 30_000)
      before = Peer.call(peer, Node, :measure, [])
      pids = Peer.call(peer, Node, :pids, [])
      %{sdk_starts: starts} = Peer.call(peer, Node, :recorder_stats, [])

      Enum.each(steps, &Case.inject(&1, nil, ctx, opts))
      violations(ctx, steps, before, pids, starts)
    after
      Peer.stop(peer)
      Collector.stop(collector)
    end
  end

  defp violations(ctx, steps, before, pids, starts) do
    if Peer.alive?(ctx.peer) do
      running = Peer.call(ctx.peer, Node, :appsignal_running, [])
      later_pids = Peer.call(ctx.peer, Node, :pids, [])
      data = await_data(ctx, @data_ms)
      later = Peer.call(ctx.peer, Node, :measure, [])
      %{sdk_starts: later_starts} = Peer.call(ctx.peer, Node, :recorder_stats, [])
      stop = Peer.call(ctx.peer, Node, :stop_appsignal, [@stop_ms], @stop_ms + 10_000)
      faults = Enum.count(steps, &(&1.kind in ["kill", "suspend", "reload"]))

      [
        running != true && "the :appsignal application is not running",
        later_pids.supervisor != pids.supervisor && "Appsignal.Supervisor restarted",
        data == :timeout && "no data reached the collector within #{@data_ms} ms",
        stop[:outcome] != "stopped" && "Application.stop did not return within #{@stop_ms} ms",
        later_starts - starts > 2 * faults + 2 &&
          "OpenTelemetry started #{later_starts - starts} times for #{faults} faults"
      ]
      |> Enum.filter(&is_binary/1)
      |> Kernel.++(grown(before, later))
    else
      ["the VM stopped"]
    end
  end

  defp grown(before, later) do
    profiles = later.httpc_profiles - before.httpc_profiles

    known = %{
      processes: profiles,
      ets_tables: 4 * profiles,
      atoms: 10 * profiles,
      persistent_terms: 0
    }

    for {key, slack} <- @slack, later[key] - before[key] - known[key] > slack do
      "#{key} grew by #{later[key] - before[key]} (#{known[key]} from httpc profiles)"
    end
  end

  defp await_data(ctx, timeout) do
    %{seq: seq} = Peer.call(ctx.peer, Node, :load_stats, [])
    Chaos.until(fn -> Collector.max_seq(ctx.collector) > seq end, timeout)
  end
end
