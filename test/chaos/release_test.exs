defmodule AppsignalTest.Chaos.ReleaseTest do
  use ExUnit.Case

  alias AppsignalTest.Chaos
  alias AppsignalTest.Chaos.{Collector, Report}
  alias AppsignalTest.Release

  @moduletag :chaos
  @moduletag timeout: :infinity

  @script Path.expand("release/fault.exs", __DIR__)

  @cases [
    {"keeper killed 3 times, each time once restarted",
     %{"CHAOS_TARGET" => "keeper", "CHAOS_TIMES" => "3"}},
    {"keeper killed 4 times, each time once restarted",
     %{"CHAOS_TARGET" => "keeper", "CHAOS_TIMES" => "4"}},
    {"SDK supervisor killed once", %{"CHAOS_TARGET" => "sdk", "CHAOS_TIMES" => "1"}},
    {"SDK supervisor killed 4 times, each time once restarted",
     %{"CHAOS_TARGET" => "sdk", "CHAOS_TIMES" => "4"}},
    {"SDK supervisor killed every 100 ms for 30 s",
     %{"CHAOS_TARGET" => "sdk", "CHAOS_LOOP_MS" => "30000"}},
    {"keeper killed every 100 ms for 30 s",
     %{"CHAOS_TARGET" => "keeper", "CHAOS_LOOP_MS" => "30000"}},
    {"check-ins every 200 ms for 20 s to a plain HTTP logging endpoint",
     %{"CHAOS_TARGET" => "none", "CHAOS_LOOP_MS" => "20000", "CHAOS_CHECKIN_MS" => "200"}, :http},
    {"check-ins every 2 s for 30 s to a plain HTTP logging endpoint",
     %{"CHAOS_TARGET" => "none", "CHAOS_LOOP_MS" => "30000", "CHAOS_CHECKIN_MS" => "2000"},
     :http},
    {"check-ins every 200 ms for 20 s to an HTTPS logging endpoint that refuses connections",
     %{"CHAOS_TARGET" => "none", "CHAOS_LOOP_MS" => "20000", "CHAOS_CHECKIN_MS" => "200"},
     :https},
    {"OpenTelemetry killed every 100 ms for 30 s",
     %{"CHAOS_TARGET" => "opentelemetry", "CHAOS_LOOP_MS" => "30000"}}
  ]

  @finch Enum.map(
           1..5,
           &{"Finch supervisor killed once, run #{&1} of 5",
            %{"CHAOS_TARGET" => "finch", "CHAOS_TIMES" => "1"}}
         ) ++
           Enum.map(
             1..5,
             &{"Finch supervisor killed once after a check-in, run #{&1} of 5",
              %{
                "CHAOS_TARGET" => "finch",
                "CHAOS_TIMES" => "1",
                "CHAOS_CHECKIN_MS" => "600000",
                "CHAOS_DELAY_MS" => "1000"
              }, :https}
           )

  test "records which faults stop a release's node" do
    opts = Chaos.options()
    File.mkdir_p!(opts.out)
    path = Release.build()

    results =
      Path.join(opts.out, "results-otp#{Chaos.otp_slug()}.jsonl")

    for release_case <- @cases ++ @finch,
        {name, env, logging} = with_logging(release_case),
        opts.only == nil or "release: #{name}" =~ Regex.compile!(opts.only) do
      result = run(name, env, logging, path)
      File.write!(results, Jason.encode!(result) <> "\n", [:append])
      IO.puts("#{Report.verdict(result)}  #{result.id}")
    end
  end

  defp with_logging({name, env}), do: {name, env, nil}
  defp with_logging(release_case), do: release_case

  defp run(name, env, logging, path) do
    collector = Collector.start()

    try do
      env =
        env
        |> Map.merge(logging_env(logging, collector))
        |> Map.merge(%{
          "APPSIGNAL_COLLECTOR_ENDPOINT" => Collector.url(collector),
          "APPSIGNAL_RELEASE_SCRIPT" => @script,
          "APPSIGNAL_LOG" => "stdout"
        })

      {port, booted} = Release.start(path, env)
      assert booted =~ "mode: collector"
      {output, exit} = await(port, "", System.monotonic_time(:millisecond) + 180_000)

      {output, status, stop_ms} =
        case exit do
          nil ->
            {stopped, status, ms} = Release.stop(port)
            {output <> stopped, status, ms}

          status ->
            {output, status, nil}
        end

      %{
        id: "release: #{name}",
        group: "release",
        mode: "collector",
        scale: 1,
        otp: Chaos.otp(),
        elixir: System.version(),
        node_alive: exit == nil,
        node_down: if(exit, do: "the release exited with status #{exit}"),
        exit_status: status,
        stop: if(stop_ms, do: %{outcome: "stopped", ms: stop_ms}),
        fault_result: %{outcome: chaos_lines(output)},
        logs: %{lines: for(line <- interesting(output), do: %{line: line, count: 1})}
      }
    after
      Collector.stop(collector)
    end
  end

  defp logging_env(nil, _collector), do: %{}

  defp logging_env(:http, collector),
    do: %{"APPSIGNAL_LOGGING_ENDPOINT" => Collector.url(collector)}

  defp logging_env(:https, _collector),
    do: %{"APPSIGNAL_LOGGING_ENDPOINT" => Collector.refused_url("https")}

  defp await(port, output, deadline) do
    deadline =
      if output =~ "chaos: done",
        do: min(deadline, System.monotonic_time(:millisecond) + 10_000),
        else: deadline

    receive do
      {^port, {:data, data}} ->
        if output =~ "chaos: done",
          do: await_more(port, output <> data, deadline),
          else: await(port, output <> data, deadline)

      {^port, {:exit_status, status}} ->
        {output, status}
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> {output, nil}
    end
  end

  defp await_more(port, output, deadline) do
    receive do
      {^port, {:data, data}} -> await_more(port, output <> data, deadline)
      {^port, {:exit_status, status}} -> {output, status}
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> {output, nil}
    end
  end

  defp chaos_lines(output) do
    output
    |> String.split("\n")
    |> Enum.filter(&String.starts_with?(&1, "chaos:"))
    |> Enum.map_join("; ", &String.replace_prefix(&1, "chaos: ", ""))
  end

  defp interesting(output) do
    output
    |> String.split("\n")
    |> Enum.filter(
      &(&1 =~ ~r/exited|shutdown|max_restart|OpenTelemetry|appsignal\]|Scheduler|Finch|badarg/)
    )
    |> Enum.map(&String.slice(&1, 0, 300))
    |> Enum.uniq()
    |> Enum.take(15)
  end
end
