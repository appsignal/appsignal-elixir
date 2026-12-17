defmodule AppsignalTest.Chaos.Cases do
  @moduledoc """
  The chaos cases: every fault for every process found in the trees, and the
  scenarios that combine faults, break the collector, reload or stop AppSignal
  at bad moments, or measure the cost of restarts.
  """

  @sdk ["Appsignal.Supervisor", "Appsignal.OpenTelemetry.SDK"]
  @opentelemetry @sdk ++ [":opentelemetry"]
  @keeper ["Appsignal.Supervisor", "Appsignal.OpenTelemetry.Keeper"]

  @doc """
  Each process killed once with `:kill`, once with another abnormal reason,
  sent a message it does not expect, killed every 100 milliseconds for a
  while, and suspended for a while. The
  processes of the OpenTelemetry branches and the keeper are also frozen,
  and AppSignal is stopped while they are suspended or frozen.
  """
  def sweep(processes) do
    for process <- processes, fault <- faults(process) do
      %{
        id: "#{Enum.join(process.path, " / ")} · #{label(fault)}",
        group: "sweep",
        target: process,
        fault: fault,
        mode: "collector"
      }
    end
  end

  defp faults(%{group: "collector"} = process) do
    faults(%{process | group: "appsignal"}) ++
      [
        %{kind: "freeze"},
        %{kind: "during", inner: %{kind: "suspend", duration_ms: 40_000}, then: "stop"},
        %{kind: "during", inner: %{kind: "freeze", duration_ms: 40_000}, then: "stop"}
      ]
  end

  defp faults(_process) do
    [
      %{kind: "kill"},
      %{kind: "exit"},
      %{kind: "message"},
      %{kind: "kill_loop"},
      %{kind: "suspend"}
    ]
  end

  @doc "The scenarios, in collector mode unless they say otherwise."
  def scenarios(processes) do
    tracer_provider = path(processes, ":otel_tracer_provider_global")
    opentelemetry_sup = path(processes, ":opentelemetry_sup") || @opentelemetry
    span_processors = path(processes, ":otel_span_processor_sup_global")

    [
      scenario("keeper killed 3 times, each time once restarted", %{
        kind: "kill_n",
        path: @keeper,
        times: 3
      }),
      scenario("keeper killed 4 times, each time once restarted", %{
        kind: "kill_n",
        path: @keeper,
        times: 4
      }),
      scenario("SDK supervisor killed 3 times, each time once restarted", %{
        kind: "kill_n",
        path: @sdk,
        times: 3
      }),
      scenario("SDK supervisor killed 4 times, each time once restarted", %{
        kind: "kill_n",
        path: @sdk,
        times: 4
      }),
      scenario(
        "keeper suspended while OpenTelemetry stops",
        during(%{kind: "suspend", path: @keeper}, %{kill: @opentelemetry})
      ),
      scenario(
        "OpenTelemetry's supervisor suspended while its tracer provider stops",
        during(%{kind: "suspend", path: opentelemetry_sup}, %{kill: tracer_provider})
      ),
      repeat(10, fn n ->
        scenario(
          "span processors killed 300 ms after the measurement, run #{n} of 10",
          %{
            kind: "sequence",
            steps: [%{kind: "idle", duration_ms: 300}, %{kind: "kill", path: span_processors}]
          },
          scale: 100
        )
      end),
      scenario("collector refuses connections for 20 s", collector("down")),
      scenario("collector answers 500 for 20 s", collector("500")),
      scenario("collector answers after 5 s for 20 s", collector("slow")),
      scenario("collector answers nothing for 20 s", collector("blackhole")),
      scenario("reload", %{kind: "reload"}),
      scenario(
        "reload while the collector refuses connections",
        during(collector("down"), "reload")
      ),
      scenario(
        "reload while the keeper is suspended",
        during(%{kind: "suspend", path: @keeper}, "reload")
      ),
      scenario(
        "reload while OpenTelemetry's supervisor is suspended",
        during(%{kind: "suspend", path: opentelemetry_sup}, "reload")
      ),
      scenario(
        "reload while OpenTelemetry is killed every 100 ms",
        during(%{kind: "kill_loop", path: @opentelemetry}, "reload")
      ),
      scenario("stop while the collector refuses connections", during(collector("down"), "stop")),
      scenario("stop while the collector answers 500", during(collector("500"), "stop")),
      scenario("stop while the collector answers after 5 s", during(collector("slow"), "stop")),
      scenario(
        "stop while the collector answers nothing",
        during(collector("blackhole"), "stop")
      ),
      scenario(
        "stop while OpenTelemetry is killed every 100 ms",
        during(%{kind: "kill_loop", path: @opentelemetry}, "stop")
      ),
      scenario(
        "stop right after OpenTelemetry stopped",
        during(%{kind: "kill", path: @opentelemetry}, "stop")
      ),
      scenario(
        "stop right after the SDK supervisor was killed",
        during(%{kind: "kill", path: @sdk}, "stop")
      ),
      scenario("stop while OpenTelemetry restarts, controller held", %{
        kind: "stop_mid_restart",
        path: @opentelemetry
      }),
      scenario("OpenTelemetry restarts while the controller is held for 20 s", %{
        kind: "hold_controller",
        path: @opentelemetry,
        duration_ms: 20_000
      }),
      scenario(
        "OpenTelemetry stopped and started again 100 times",
        %{kind: "restart_cycles", path: @opentelemetry, times: 100},
        scale: 1_000
      ),
      scenario(
        "agent mode: kill the reloader",
        %{kind: "kill", path: ["Appsignal.Supervisor", "Appsignal.Reloader"]},
        mode: "agent"
      ),
      scenario("agent mode: reload", %{kind: "reload"}, mode: "agent")
    ]
    |> List.flatten()
  end

  defp repeat(times, fun), do: Enum.map(1..times, fun)

  @doc """
  The cases that break AppSignal's Finch, which sends check-ins in both modes:
  killed from outside, giving up after its own children crash, losing pools,
  and failing to start again. The load sends requests through it throughout,
  over TLS to a port that refuses them unless the case says otherwise.
  """
  def finch(processes) do
    finch = path(processes, "AppsignalFinch.Supervisor")
    manager = path(processes, "AppsignalFinch.PoolManager")
    registry = path(processes, "AppsignalFinch")
    pools = path(processes, "AppsignalFinch.PoolSupervisor")
    gives_up = &%{kind: "exhaust", path: manager, until: finch, episodes: &1, gap_ms: &2}

    [
      repeat(5, fn n ->
        finch("Finch: its supervisor killed, run #{n} of 5", %{kind: "kill", path: finch})
      end),
      repeat(10, fn n ->
        finch("Finch: its registry killed, run #{n} of 10", %{kind: "kill", path: registry})
      end),
      for times <- 1..4 do
        finch(
          "Finch: gives up #{times} times in a row as its pool manager crashes",
          gives_up.(times, 0)
        )
      end,
      finch(
        "Finch: gives up 4 times, 2 s apart, as its pool manager crashes",
        gives_up.(4, 2_000)
      ),
      finch("Finch: its pools crash every 100 ms for 30 s", %{
        kind: "pool_crashes",
        path: pools,
        duration_ms: 30_000
      }),
      finch(
        "Finch: boots with SSLKEYLOGFILE in a missing directory",
        %{kind: "idle", duration_ms: 0},
        keylog: "missing"
      ),
      finch(
        "Finch: gives up once after the directory of SSLKEYLOGFILE was removed",
        %{kind: "sequence", steps: [%{kind: "remove_keylog"}, gives_up.(1, 0)]},
        keylog: "writable"
      ),
      finch("Finch: sends to a plain HTTP URL", %{kind: "idle", duration_ms: 1_000},
        finch: "http"
      ),
      finch("agent mode: Finch: its supervisor killed", %{kind: "kill", path: finch},
        mode: "agent"
      ),
      finch("agent mode: Finch: gives up 4 times in a row", gives_up.(4, 0), mode: "agent")
    ]
    |> List.flatten()
  end

  defp finch(id, fault, opts \\ []) do
    id
    |> scenario(fault, Keyword.put(opts, :group, "finch"))
    |> Map.put(:finch, Keyword.get(opts, :finch, "https"))
    |> Map.merge(Map.new(Keyword.take(opts, [:keylog])))
  end

  @doc """
  The cases that measure what restarts cost, with the keeper waiting as long
  as in production, to run one at a time: OpenTelemetry killed every 100
  milliseconds for 30 seconds, and 30 seconds without a fault to compare with.
  """
  def storm do
    [
      scenario(
        "storm: OpenTelemetry killed every 100 ms for 30 s, production waits",
        %{
          kind: "kill_loop",
          path: @opentelemetry,
          duration_ms: 30_000
        },
        scale: 1,
        group: "storm"
      ),
      scenario("storm: no fault for 30 s, production waits", %{kind: "idle", duration_ms: 30_000},
        scale: 1,
        group: "storm"
      )
    ]
  end

  defp scenario(id, fault, opts \\ []) do
    %{
      id: id,
      group: Keyword.get(opts, :group, "scenario"),
      fault: fault,
      mode: Keyword.get(opts, :mode, "collector")
    }
    |> Map.merge(Map.new(Keyword.take(opts, [:scale])))
  end

  defp during(inner, action), do: %{kind: "during", inner: inner, then: action}

  defp collector(mode), do: %{kind: "collector", mode: mode}

  defp path(processes, name) do
    Enum.find_value(processes, fn process -> process.name == name && process.path end)
  end

  @doc "How a fault reads in a case id and in the table."
  def label(%{kind: "kill"}), do: "kill"
  def label(%{kind: "exit"}), do: "exit (abnormal reason)"
  def label(%{kind: "message"}), do: "unexpected message"
  def label(%{kind: "kill_loop"}), do: "kill every 100 ms"
  def label(%{kind: "suspend"}), do: "suspend"
  def label(%{kind: "freeze"}), do: "freeze"

  def label(%{kind: "during", inner: %{kind: "suspend"}, then: "stop"}),
    do: "stop while suspended"

  def label(%{kind: "during", inner: %{kind: "freeze"}, then: "stop"}), do: "stop while frozen"
  def label(%{kind: kind}), do: kind
end
