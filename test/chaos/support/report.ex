defmodule AppsignalTest.Chaos.Report do
  @moduledoc """
  Renders the chaos results in a directory (`results-*.jsonl`, one case per
  line, the last run of a case winning) as a Markdown failure-mode table: the
  cases that break one of AppSignal's promises first, ranked by harm, then
  every case, with what happened and what it means for the application.

  The promises, in order of harm:

    1. AppSignal never stops the application's node.
    2. AppSignal never keeps a deploy from stopping the node.
    3. AppSignal does not degrade the application or its VM: no failed or
       slow calls into AppSignal, no leaks, no costly restart storms.
    4. AppSignal does not stop sending data for good: once a fault clears,
       data reaches the collector again.
    5. Agent mode runs no OpenTelemetry.
  """

  @slow_stop_ms 5_000
  @slow_call_ms 1_000
  @slack %{
    "processes" => 5,
    "ets_tables" => 2,
    "atoms" => 100,
    "persistent_terms" => 20,
    "monitors" => 5
  }
  @memory_slack 8 * 1024 * 1024

  @doc "Writes the report for the results in `dir` to `path`."
  def write(dir, path) do
    File.mkdir_p!(Path.dirname(path))

    results =
      for result <- results(dir), do: Map.put(result, "log_secrets", secrets?(dir, result))

    File.write!(path, render(results, trees(dir), agent(dir), properties(dir)))
  end

  @doc "The results in `dir`, the last run of each case on each OTP version."
  def results(dir) do
    dir
    |> Path.join("results-*.jsonl")
    |> Path.wildcard()
    |> Enum.flat_map(&(&1 |> File.read!() |> String.split("\n", trim: true)))
    |> Enum.map(&Jason.decode!/1)
    |> Enum.reduce(%{}, fn result, acc -> Map.put(acc, {result["id"], result["otp"]}, result) end)
    |> Map.values()
  end

  defp secrets?(dir, result) do
    log = Path.join([dir, "logs", "#{AppsignalTest.Chaos.Case.slug(result["id"])}.log"])

    case File.read(log) do
      {:ok, contents} -> String.contains?(contents, "push_api_key")
      {:error, _reason} -> false
    end
  end

  defp trees(dir) do
    dir
    |> Path.join("tree-otp*.json")
    |> Path.wildcard()
    |> Enum.sort()
    |> Enum.map(fn path ->
      otp = path |> Path.basename(".json") |> String.replace_prefix("tree-otp", "")
      {otp, path |> File.read!() |> Jason.decode!()}
    end)
  end

  defp properties(dir) do
    dir
    |> Path.join("properties-summary-otp*.json")
    |> Path.wildcard()
    |> Enum.sort()
    |> Enum.map(fn path ->
      otp = path |> Path.basename(".json") |> String.replace_prefix("properties-summary-otp", "")
      summary = path |> File.read!() |> Jason.decode!()
      failures = Path.join(dir, "properties-otp#{otp}.jsonl")

      shrunk =
        if File.exists?(failures) do
          failures
          |> File.read!()
          |> String.split("\n", trim: true)
          |> Enum.map(&Jason.decode!/1)
          |> Enum.filter(&(&1["started"] == summary["started"]))
          |> List.last()
        end

      {otp, summary, shrunk}
    end)
  end

  defp agent(dir) do
    dir
    |> Path.join("agent-otp*.json")
    |> Path.wildcard()
    |> Enum.sort()
    |> Enum.map(fn path ->
      otp = path |> Path.basename(".json") |> String.replace_prefix("agent-otp", "")
      {otp, path |> File.read!() |> Jason.decode!()}
    end)
  end

  @doc "A short verdict for one result, as the sweep prints it."
  def verdict(result) do
    result = result |> Jason.encode!() |> Jason.decode!()

    case broken(result) do
      [] -> "ok   "
      broken -> "P#{broken |> Enum.map(& &1.promise) |> Enum.min()}   "
    end
  end

  @doc """
  The promises `result` breaks, as maps with `:promise`, `:harm` (higher is
  worse, to rank cases breaking the same promise) and `:what`.
  """
  def broken(%{"error" => error}) when is_binary(error), do: []

  def broken(%{"boot_failed" => true} = result) do
    reports = Enum.map_join(result["supervisor_reports"] || [], " / ", & &1["line"])

    [
      %{
        promise: 1,
        harm: 100,
        what:
          "AppSignal failed to start, so a release does not boot: " <>
            String.slice(reports, 0, 300)
      }
    ]
  end

  def broken(result) do
    Enum.reject(
      [
        node_stopped(result),
        stop_hung(result),
        stop_slow(result),
        failed_calls(result),
        slow_calls(result),
        leaks(result),
        no_recovery(result),
        agent_mode(result)
      ],
      &is_nil/1
    )
  end

  defp node_stopped(%{"node_alive" => false} = result) do
    %{
      promise: 1,
      harm: 100,
      what: "The VM stopped#{why_stopped(result)}.#{scaled(result)}",
      outside: outside_collector?(result)
    }
  end

  defp node_stopped(_result), do: nil

  defp scaled(%{"scale" => scale}) when is_integer(scale) and scale > 1,
    do: " The keeper waited #{scale} times less than in production."

  defp scaled(_result), do: ""

  defp outside_collector?(%{"target" => %{"group" => "appsignal"}}), do: true
  defp outside_collector?(_result), do: false

  defp why_stopped(result) do
    lines = (result["logs"] || %{})["lines"] || []

    gave_up =
      for %{"line" => line} <- lines,
          [_, child, supervisor] <-
            [
              Regex.run(
                ~r/Child (\S+) of Supervisor (\S+) caused shutdown, \*\* \(exit\) :reached_max_restart_intensity/,
                line
              )
            ],
          do: "`#{supervisor}` gave up restarting `#{child}`"

    exited =
      for %{"line" => line} <- lines,
          [_, reason] <- [Regex.run(~r/Application appsignal exited: (\S+)/, line)],
          do: "the `:appsignal` application exited with `#{reason}`"

    case gave_up ++ Enum.take(exited, 1) do
      [] -> ""
      reasons -> ": " <> Enum.join(reasons, ", then ")
    end
  end

  defp stop_hung(%{"stop" => %{"outcome" => "timeout"} = stop}) do
    %{
      promise: 2,
      harm: 90,
      what:
        "`Application.stop(:appsignal)` did not return within #{seconds(stop["ms"])}: a deploy " <>
          "waits until it kills the node. Waiting: #{Enum.join(stop["blocked"] || [], "; ")}"
    }
  end

  defp stop_hung(_result), do: nil

  defp stop_slow(%{"stop" => %{"outcome" => "stopped", "ms_after_release" => ms}})
       when ms > @slow_stop_ms do
    %{
      promise: 2,
      harm: 50 + div(ms, 1_000),
      what: "Stopping AppSignal took #{seconds(ms)} once the application controller was let go."
    }
  end

  defp stop_slow(%{"stop" => %{"ms_after_release" => _}}), do: nil

  defp stop_slow(%{"stop" => %{"outcome" => "stopped", "ms" => ms}}) when ms > @slow_stop_ms do
    %{promise: 2, harm: 50 + div(ms, 1_000), what: "Stopping AppSignal took #{seconds(ms)}."}
  end

  defp stop_slow(_result), do: nil

  defp failed_calls(%{"load" => %{"errors" => errors} = load}) when errors > 0 do
    %{
      promise: 3,
      harm: 80,
      what:
        "#{errors} of #{load["calls"]} calls into AppSignal raised or exited, as an " <>
          "application's requests would: #{Enum.join(load["error_samples"], "; ")}"
    }
  end

  defp failed_calls(_result), do: nil

  defp slow_calls(%{"load" => %{"max_latency_us" => us} = load}) do
    stuck = load["inflight"] || 0

    cond do
      stuck > 0 ->
        %{
          promise: 3,
          harm: 75,
          what:
            "#{stuck} calls into AppSignal had not returned at the end, the oldest after " <>
              "#{seconds(load["oldest_inflight_ms"])}."
        }

      us > @slow_call_ms * 1_000 ->
        %{
          promise: 3,
          harm: 60,
          what: "A call into AppSignal took #{seconds(div(us, 1_000))}, as a request would wait."
        }

      true ->
        nil
    end
  end

  defp slow_calls(_result), do: nil

  defp leaks(%{
         "node_alive" => true,
         "resources_before" => %{"processes" => _} = before,
         "resources_after" => %{"processes" => _} = later
       }) do
    grown =
      for {key, slack} <- @slack, later[key] - before[key] > slack do
        "#{key} +#{later[key] - before[key]}#{new_tables(key, before, later)}"
      end

    memory =
      later["memory_bytes"] - later["harness_bytes"] -
        (before["memory_bytes"] - before["harness_bytes"])

    grown = if memory > @memory_slack, do: grown ++ ["memory +#{mb(memory)}"], else: grown

    if grown != [] do
      %{
        promise: 3,
        harm: 40,
        what: "The VM holds more after the fault than before: #{Enum.join(grown, ", ")}.",
        leak: leak_signature(before, later)
      }
    end
  end

  defp leaks(_result), do: nil

  defp leak_signature(%{"named_ets_tables" => before}, %{"named_ets_tables" => later}) do
    (later -- before)
    |> Enum.map(&table_prefix/1)
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.join(", ")
  end

  defp leak_signature(_before, _later), do: ""

  defp table_prefix(table), do: table |> String.split("<") |> hd() |> String.trim_leading(":\"")

  defp new_tables("ets_tables", %{"named_ets_tables" => before}, %{"named_ets_tables" => later}) do
    added =
      (later -- before)
      |> Enum.map(&table_prefix/1)
      |> Enum.frequencies()
      |> Enum.sort_by(&(-elem(&1, 1)))
      |> Enum.map_join(", ", fn {prefix, count} -> "`#{prefix}…` #{count}" end)

    if added == "", do: "", else: " (#{added})"
  end

  defp new_tables(_key, _before, _later), do: ""

  defp no_recovery(
         %{"mode" => "collector", "node_alive" => true, "recovery_data_ms" => nil} = result
       ) do
    if result["stopped_during_fault"] do
      nil
    else
      %{
        promise: 4,
        harm: 30,
        what: "No data reached the collector within a minute after the fault cleared."
      }
    end
  end

  defp no_recovery(_result), do: nil

  defp agent_mode(%{"mode" => "agent", "booted_mode" => mode}) when mode != "agent" do
    %{
      promise: 5,
      harm: 20,
      what: "AppSignal booted in #{mode} mode without a collector endpoint."
    }
  end

  defp agent_mode(_result), do: nil

  @doc "The Markdown report for `results`."
  def render(results, trees, agent \\ [], properties \\ []) do
    results = Enum.sort_by(results, &{group_order(group(&1)), &1["id"], &1["otp"]})

    [
      header(results),
      broken_section(results),
      release_section(results),
      agent_section(agent),
      tree_section(trees),
      sweep_section(results),
      scenario_section(results, "scenario", "Scenarios"),
      scenario_section(results, "finch", "AppSignal's Finch"),
      cost_section(results),
      properties_section(properties),
      observations_section(results),
      errors_section(results)
    ]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n\n")
    |> Kernel.<>("\n")
  end

  defp group(%{"group" => group}) when is_binary(group), do: group
  defp group(%{"target" => target}) when is_map(target), do: "sweep"
  defp group(_result), do: "scenario"

  defp group_order("release"), do: 0
  defp group_order("sweep"), do: 1
  defp group_order("scenario"), do: 2
  defp group_order("finch"), do: 3
  defp group_order(_storm), do: 4

  defp header(results) do
    versions =
      results
      |> Enum.map(&"OTP #{&1["otp"]} / Elixir #{&1["elixir"]}")
      |> Enum.uniq()
      |> Enum.join(", ")

    scales = results |> Enum.map(& &1["scale"]) |> Enum.uniq() |> Enum.sort() |> Enum.join(", ")

    """
    # 09a — Collector-mode failure modes

    Generated by the chaos harness (`script/chaos`) from #{length(results)} cases on #{versions}.
    Regenerate with `CHAOS_REPORT=<this file> script/chaos`, or rerender the last results with
    `script/chaos render`. Do not edit by hand.

    Each case boots AppSignal in collector mode in a VM of its own, with every application
    permanent as in a release, a fake collector, and light load (a span through the OpenTelemetry
    API, a span through `Appsignal.instrument/2` and a custom metric, every 50 ms, each from a new
    process). It waits for data to reach the collector, injects the fault, waits for data to reach
    the collector again, measures the VM, and stops AppSignal with `Application.stop(:appsignal)`.
    The keeper's waits are divided by the case's scale (#{scales}): a recovery that waits on the
    keeper takes that many times longer in production, and the keeper's log lines quote the
    production wait. Spans are exported every 200 ms instead of every 5 s.
    """
    |> String.trim_trailing()
  end

  defp broken_section(results) do
    broken = for result <- results, do: {result, broken(result)}

    rows =
      Enum.sort_by(case_rows(broken) ++ leak_rows(broken) ++ outside_rows(broken), fn
        {worst, id, _, _} -> {worst.promise, -worst.harm, id}
      end)

    body =
      case rows do
        [] ->
          "No case broke a promise."

        rows ->
          table(
            ["Promise", "Case", "OTP", "What happened"],
            for {worst, id, otp, broken} <- rows do
              [
                "#{worst.promise}",
                id,
                otp,
                broken
                |> Enum.sort_by(&{&1.promise, -&1.harm})
                |> Enum.map_join(" ", &cell(&1.what))
              ]
            end
          )
      end

    """
    ## Cases that break a promise

    Ranked by harm: the promise broken (1 is worst: the node stops; 2: a deploy hangs or is slow;
    3: the application or VM is degraded; 4: data stops for good; 5: agent mode changed), then how
    badly within it.

    #{body}
    """
    |> String.trim_trailing()
  end

  defp release_section(results) do
    release = Enum.filter(results, &(group(&1) == "release"))

    if release == [] do
      ""
    else
      rows =
        for result <- release do
          [
            cell(String.replace_prefix(result["id"], "release: ", "")),
            result["otp"],
            cell(release_outcome(result)),
            cell(impact(result))
          ]
        end

      """
      ## In a release

      test/release built as a release (`MIX_ENV=prod`, the keeper's production waits, applications
      permanent as a release's boot script starts them), booted with a collector endpoint, and the
      fault injected from inside it once booted (test/chaos/release/fault.exs).

      #{table(["Fault", "OTP", "Outcome", "Impact on the application"], rows)}
      """
      |> String.trim_trailing()
    end
  end

  defp release_outcome(result) do
    [
      result["fault_result"]["outcome"],
      if(result["node_alive"], do: stop(result["stop"]), else: result["node_down"])
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join("; ")
  end

  defp agent_section([]), do: ""

  defp agent_section(agent) do
    Enum.map_join(agent, "\n\n", fn {otp, observed} ->
      rows =
        for child <- observed["children"] do
          [
            child["id"],
            child["type"],
            if(child["running"], do: "running", else: "not started (`:ignore`)")
          ]
        end

      others =
        for {key, label} <- [
              {"registered", "registered OpenTelemetry processes"},
              {"applications", "started OpenTelemetry applications"},
              {"persistent_terms", "OpenTelemetry `:persistent_term` keys"},
              {"ets_tables", "OpenTelemetry ETS tables"}
            ] do
          case observed[key] do
            [] -> "- No #{label}."
            found -> "- #{String.capitalize(label)}: #{Enum.join(found, ", ")}."
          end
        end

      """
      ## Agent mode on OTP #{otp}

      AppSignal booted without a collector endpoint (test/chaos/agent_mode_test.exs, which fails
      when any of this changes). Compared with 2.x (`Tracer`, `Monitor`, `Probes`,
      `CheckIn.Scheduler`, `AppsignalFinch`), agent mode adds a running `Appsignal.Reloader` and
      two children that return `:ignore`.

      #{table(["Child of Appsignal.Supervisor", "Type", "State"], rows)}

      #{Enum.join(others, "\n")}
      """
      |> String.trim_trailing()
    end)
  end

  defp case_rows(broken) do
    for {result, breaks} <- broken,
        breaks = Enum.reject(breaks, &(Map.has_key?(&1, :leak) or Map.get(&1, :outside))),
        breaks != [],
        worst = Enum.min_by(breaks, &{&1.promise, -&1.harm}),
        do: {worst, cell(result["id"]), result["otp"], breaks}
  end

  defp leak_rows(broken) do
    leaks = for {result, breaks} <- broken, %{leak: _} = leak <- breaks, do: {result, leak}

    for {{signature, otp}, found} <-
          Enum.group_by(leaks, fn {result, leak} -> {leak.leak, result["otp"]} end) do
      {result, leak} = Enum.max_by(found, fn {result, _leak} -> restarts(result) end)

      what =
        "#{length(found)} cases leave more behind than they found#{signature_text(signature)}. " <>
          "The most restarts (#{restarts(result)}, in \"#{result["id"]}\"): " <> leak.what

      {leak, "#{length(found)} cases", otp, [%{leak | what: what}]}
    end
  end

  defp outside_rows(broken) do
    outside =
      for {result, breaks} <- broken, Enum.any?(breaks, &Map.get(&1, :outside)), do: result

    for {otp, found} <- Enum.group_by(outside, & &1["otp"]) do
      names =
        found
        |> Enum.map(&"`#{&1["target"]["name"]}` (#{label(&1["fault"])})")
        |> Enum.uniq()

      what =
        "The VM stopped: AppSignal's supervisor gave up restarting a process outside collector " <>
          "mode, as it does in agent mode and in 2.x: #{Enum.join(names, ", ")}."

      worst = %{promise: 1, harm: 90, what: what}
      {worst, "#{length(found)} cases", otp, [worst]}
    end
  end

  defp signature_text(""), do: ""
  defp signature_text(signature), do: ", in new ETS tables named #{signature}…"

  defp tree_section([]), do: ""

  defp tree_section(trees) do
    Enum.map_join(trees, "\n\n", fn {otp, processes} ->
      rows =
        for process <- processes do
          depth = length(process["path"]) - 1

          [
            String.duplicate("  ", depth) <> "`#{process["name"]}`",
            process["type"],
            process["restart"],
            process["group"]
          ]
        end

      """
      ## The tree on OTP #{otp}

      The processes the sweep found by walking `Appsignal.Supervisor` and the OpenTelemetry
      applications' supervisors, after boot in collector mode.

      #{table(["Process", "Type", "Restart", "Group"], rows)}
      """
      |> String.trim_trailing()
    end)
  end

  defp sweep_section(results) do
    sweep = Enum.filter(results, &(group(&1) == "sweep"))

    if sweep == [] do
      ""
    else
      rows =
        for result <- sweep do
          target = result["target"]

          [
            "`#{target["name"]}`",
            label(result["fault"]),
            result["otp"],
            cell(outcome(result)),
            cell(impact(result))
          ]
        end

      """
      ## Every process, every fault

      Kill is `Process.exit(pid, :kill)`; exit is an exit signal with another abnormal reason,
      which a process that traps exits ignores; unexpected message sends `{:chaos, :unexpected}`; kill every 100 ms lasts #{loop_seconds(sweep)};
      suspend is `:sys.suspend/1`, which leaves the process answering only system messages and its
      parent's exit signal; freeze is `:erlang.suspend_process/1`, which leaves it doing nothing.

      #{table(["Process", "Fault", "OTP", "Outcome", "Impact on the application"], rows)}
      """
      |> String.trim_trailing()
    end
  end

  defp loop_seconds(results) do
    case Enum.find_value(results, &get_in(&1, ["settings", "loop_ms"])) do
      nil -> "a while"
      ms -> seconds(ms)
    end
  end

  defp scenario_section(results, group, title) do
    scenarios = Enum.filter(results, &(group(&1) == group))

    if scenarios == [] do
      ""
    else
      rows =
        for result <- scenarios do
          [cell(result["id"]), result["otp"], cell(outcome(result)), cell(impact(result))]
        end

      """
      ## #{title}

      #{table(["Case", "OTP", "Outcome", "Impact on the application"], rows)}
      """
      |> String.trim_trailing()
    end
  end

  defp cost_section(results) do
    measured =
      Enum.filter(results, &(is_map(&1["resources_before"]) and is_map(&1["resources_after"])))

    rows = for result <- measured, restarts(result) > 0, do: cost_row(result)
    storm = for result <- measured, group(result) == "storm", do: storm_row(result)

    case {rows, storm} do
      {[], []} ->
        ""

      _ ->
        """
        ## What restarts cost

        For every case in which OpenTelemetry started again: SDK starts, `:persistent_term` writes
        over the whole case (each write that replaces a term other than an atom or small integer
        makes the VM scan every process's heap; OpenTelemetry's batch processor also writes two
        atoms per export, which costs no scan), how long `Appsignal.OpenTelemetry.SDK.start_link/0` took (AppSignal's
        supervisor answers nothing else meanwhile), and the VM's CPU time and garbage collections
        between the measurements before and after the fault (with the load running throughout).

        #{table(["Case", "OTP", "SDK starts", "persistent_term writes", "median start", "longest start", "CPU", "GCs"], rows)}

        The storm cases run one at a time with production waits, to compare 30 s of OpenTelemetry
        being killed every 100 ms with 30 s without a fault:

        #{table(["Case", "OTP", "SDK starts", "persistent_term writes", "CPU", "GCs"], storm)}
        """
        |> String.trim_trailing()
    end
  end

  defp restarts(result), do: (result["sdk_starts"] || %{})["sdk_starts"] || 0

  defp cost_row(result) do
    before = result["resources_before"]
    later = result["resources_after"]
    starts = restarts(result)
    puts = result["sdk_starts"]["persistent_term_puts"]
    sdk_ms = (result["recorder_after"] || %{})["sdk_start_ms"] || []
    sdk_ms = Enum.drop(sdk_ms, length((result["recorder_before"] || %{})["sdk_start_ms"] || []))

    [
      cell(result["id"]),
      result["otp"],
      "#{starts}",
      "#{puts}",
      median(sdk_ms),
      maximum(sdk_ms),
      "#{later["runtime_ms"] - before["runtime_ms"]} ms",
      "#{later["garbage_collections"] - before["garbage_collections"]}"
    ]
  end

  defp storm_row(result) do
    before = result["resources_before"]
    later = result["resources_after"]
    starts = result["sdk_starts"] || %{}

    [
      cell(result["id"]),
      result["otp"],
      "#{starts["sdk_starts"]}",
      "#{starts["persistent_term_puts"]}",
      "#{later["runtime_ms"] - before["runtime_ms"]} ms",
      "#{later["garbage_collections"] - before["garbage_collections"]}"
    ]
  end

  defp properties_section([]), do: ""

  defp properties_section(properties) do
    rows =
      for {otp, summary, shrunk} <- properties do
        outcome =
          if summary["passed"] do
            "every sequence kept the promises"
          else
            steps = Enum.map_join(shrunk["steps"] || [], ", ", &step/1)
            "failed; shrunk to #{steps}: #{Enum.join(shrunk["violations"] || [], "; ")}"
          end

        [otp, "#{summary["runs"]}", cell(outcome)]
      end

    """
    ## Property-based chaos

    test/chaos/properties_test.exs generates sequences of one to six steps (kill or suspend a
    process of the OpenTelemetry branch, suspend the keeper or the SDK supervisor, break the
    collector, reload, wait) and checks after each that the VM and `Appsignal.Supervisor` live on,
    data reaches the collector within 15 s, `Application.stop(:appsignal)` returns within 10 s,
    OpenTelemetry started at most twice per fault plus two, and the VM holds no more processes, ETS
    tables, atoms or `:persistent_term` keys than before, beyond the httpc profile each restart
    leaves (see the cases above). Keeper waits are 100 times shorter than in production.

    #{table(["OTP", "Sequences", "Outcome"], rows)}
    """
    |> String.trim_trailing()
  end

  defp step(%{"kind" => "kill", "path" => path}), do: "kill `#{List.last(path)}`"

  defp step(%{"kind" => "suspend", "path" => path, "duration_ms" => ms}),
    do: "suspend `#{List.last(path)}` #{seconds(ms)}"

  defp step(%{"kind" => "collector", "mode" => mode, "duration_ms" => ms}),
    do: "collector #{mode} #{seconds(ms)}"

  defp step(%{"kind" => "idle", "duration_ms" => ms}), do: "wait #{seconds(ms)}"
  defp step(%{"kind" => kind}), do: kind

  defp observations_section(results) do
    crashes =
      for result <- results,
          outcome = get_in(result, ["fault_result", "outcome"]),
          is_binary(outcome),
          String.starts_with?(outcome, "crashed on an unexpected message"),
          do: "`#{result["target"]["name"]}`"

    secrets = for result <- results, result["log_secrets"], do: result["id"]

    items =
      [
        crashes != [] &&
          "Crash on a message they do not expect (no catch-all `handle_info/2`), and are restarted: " <>
            Enum.join(Enum.uniq(crashes), ", ") <> ".",
        secrets != [] &&
          "The push API key appears in the log lines of #{length(secrets)} cases: OpenTelemetry's " <>
            "crash reports print their state, which holds AppSignal's resource attributes."
      ]
      |> Enum.filter(&is_binary/1)

    if items == [] do
      ""
    else
      """
      ## Other observations

      #{Enum.map_join(items, "\n", &("- " <> &1))}
      """
      |> String.trim_trailing()
    end
  end

  defp errors_section(results) do
    errors = Enum.filter(results, &is_binary(&1["error"]))

    if errors == [] do
      ""
    else
      rows =
        for result <- errors,
            do: [cell(result["id"]), result["otp"], cell(String.slice(result["error"], 0, 300))]

      """
      ## Cases the harness could not run

      #{table(["Case", "OTP", "Error"], rows)}
      """
      |> String.trim_trailing()
    end
  end

  @doc "What happened in a case, in technical terms."
  def outcome(%{"error" => error}) when is_binary(error), do: "harness error"

  def outcome(%{"boot_failed" => true}), do: "AppSignal failed to start"

  def outcome(result) do
    before = result["pids_before"] || %{}
    later = result["pids_after"] || %{}
    starts = result["sdk_starts"] || %{}

    [
      fault_outcome(result),
      unless(result["node_alive"], do: "VM stopped"),
      restarted("supervisor", before, later),
      restarted("keeper", before, later),
      starts["sdk_starts"] && starts["sdk_starts"] > 0 &&
        "SDK started #{starts["sdk_starts"]}× (#{starts["sdk_ignored"]} gave up)",
      recovery(result),
      reload(result["reload"]),
      stop(result["stop"])
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join("; ")
  end

  defp fault_outcome(%{"fault_result" => %{"outcome" => outcome}})
       when outcome in ["stopped", "suspended"], do: nil

  defp fault_outcome(%{"fault_result" => %{"outcome" => outcome}}) when is_binary(outcome),
    do: outcome

  defp fault_outcome(%{"fault_result" => %{"kills" => kills}}), do: "killed #{kills}×"

  defp fault_outcome(%{"fault_result" => %{"restarts" => restarts, "timeouts" => timeouts}}),
    do: "restarted #{restarts}× (#{timeouts} timed out)"

  defp fault_outcome(%{"fault_result" => %{"error" => error}}), do: "fault failed: #{error}"
  defp fault_outcome(_result), do: nil

  defp restarted(name, before, later) do
    key = if name == "supervisor", do: "supervisor", else: name

    cond do
      not is_map(later) -> nil
      before[key] == nil or later[key] == nil -> nil
      before[key] != later[key] and name == "supervisor" -> "Appsignal.Supervisor restarted"
      before[key] != later[key] -> "#{name} restarted"
      true -> nil
    end
  end

  defp recovery(%{"mode" => "collector", "recovery_data_ms" => ms}) when is_integer(ms),
    do: "data back #{seconds(ms)} after the fault"

  defp recovery(%{"mode" => "collector", "node_alive" => true} = result) do
    if result["stopped_during_fault"], do: nil, else: "no data within a minute"
  end

  defp recovery(_result), do: nil

  defp reload(%{"outcome" => "reloaded", "ms" => ms}), do: "reload took #{seconds(ms)}"

  defp reload(%{"outcome" => "timeout", "ms" => ms}),
    do: "reload did not finish within #{seconds(ms)}"

  defp reload(_reload), do: nil

  defp stop(%{"outcome" => "stopped", "ms_after_release" => ms}),
    do: "stop took #{seconds(ms)} once the controller was let go"

  defp stop(%{"outcome" => "stopped", "ms" => ms}), do: "stop took #{seconds(ms)}"

  defp stop(%{"outcome" => "timeout", "ms" => ms}),
    do: "stop did not finish within #{seconds(ms)}"

  defp stop(_stop), do: nil

  @doc "What a case means for the application, in plain words."
  def impact(%{"error" => error}) when is_binary(error), do: "Unknown: the harness failed."

  def impact(%{"boot_failed" => true}) do
    "AppSignal does not start, and neither does the application's release."
  end

  def impact(%{"node_alive" => false}) do
    "AppSignal gives up, and takes the node down with it: the application stops."
  end

  def impact(result) do
    broken = Enum.sort_by(broken(result), &{&1.promise, -&1.harm})

    parts =
      Enum.map(broken, fn
        %{promise: 2, what: what} -> what
        %{promise: 3, what: what} -> what
        %{promise: 4} -> "AppSignal stops sending data to the collector and does not start again."
        %{what: what} -> what
      end)

    gap =
      case result do
        %{"mode" => "collector", "recovery_data_ms" => ms} when is_integer(ms) and ms > 1_000 ->
          "Data stops reaching the collector until #{seconds(ms)} after the fault.#{scaled(result)}"

        _ ->
          nil
      end

    case Enum.reject([gap | parts], &is_nil/1) do
      [] -> "None noticeable."
      parts -> Enum.join(parts, " ")
    end
  end

  defp label(fault), do: AppsignalTest.Chaos.Cases.label(atomize(fault))

  defp atomize(%{} = map), do: Map.new(map, fn {k, v} -> {String.to_atom(k), atomize(v)} end)
  defp atomize(value), do: value

  defp maximum([]), do: "-"
  defp maximum(values), do: "#{Enum.max(values)} ms"

  defp median([]), do: "-"

  defp median(values) do
    sorted = Enum.sort(values)
    "#{Enum.at(sorted, div(length(sorted), 2))} ms"
  end

  defp seconds(nil), do: "?"
  defp seconds(ms) when ms < 1_000, do: "#{ms} ms"
  defp seconds(ms), do: "#{Float.round(ms / 1_000, 1)} s"

  defp mb(bytes), do: "#{Float.round(bytes / 1_048_576, 1)} MB"

  defp table(headers, rows) do
    [
      "| " <> Enum.join(headers, " | ") <> " |",
      "|" <> String.duplicate(" --- |", length(headers))
      | Enum.map(rows, fn row -> "| " <> Enum.map_join(row, " | ", &to_string/1) <> " |" end)
    ]
    |> Enum.join("\n")
  end

  defp cell(nil), do: ""

  defp cell(text),
    do: text |> to_string() |> String.replace("|", "\\|") |> String.replace("\n", " ")
end
