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
    {"OpenTelemetry killed every 100 ms for 30 s",
     %{"CHAOS_TARGET" => "opentelemetry", "CHAOS_LOOP_MS" => "30000"}}
  ]

  test "records which faults stop a release's node" do
    opts = Chaos.options()
    File.mkdir_p!(opts.out)
    path = Release.build()
    results = Path.join(opts.out, "results-otp#{System.otp_release()}.jsonl")

    for {name, env} <- @cases,
        opts.only == nil or "release: #{name}" =~ Regex.compile!(opts.only) do
      result = run(name, env, path)
      File.write!(results, Jason.encode!(result) <> "\n", [:append])
      IO.puts("#{Report.verdict(result)}  #{result.id}")
    end
  end

  defp run(name, env, path) do
    collector = Collector.start()

    try do
      env =
        Map.merge(env, %{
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
        otp: System.otp_release(),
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

  defp await(port, output, deadline) do
    timeout =
      if output =~ "chaos: done",
        do: 10_000,
        else: max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {^port, {:data, data}} -> await(port, output <> data, deadline)
      {^port, {:exit_status, status}} -> {output, status}
    after
      timeout -> {output, nil}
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
    |> Enum.filter(&(&1 =~ ~r/exited|shutdown|max_restart|OpenTelemetry|appsignal\]/))
    |> Enum.map(&String.slice(&1, 0, 300))
    |> Enum.uniq()
    |> Enum.take(15)
  end
end
