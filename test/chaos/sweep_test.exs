defmodule AppsignalTest.Chaos.SweepTest do
  use ExUnit.Case

  alias AppsignalTest.Chaos
  alias AppsignalTest.Chaos.{Case, Cases, Collector, Node, Peer, Report}

  @moduletag :chaos
  @moduletag timeout: :infinity

  test "records what every fault in the sweep does" do
    opts = Chaos.options()
    File.mkdir_p!(opts.out)

    processes = processes()

    File.write!(
      Path.join(opts.out, "tree-otp#{Chaos.otp_slug()}.json"),
      Jason.encode!(processes, pretty: true)
    )

    results =
      Path.join(opts.out, "results-otp#{Chaos.otp_slug()}.jsonl")

    cases =
      only(
        Cases.sweep(processes) ++ Cases.scenarios(processes) ++ Cases.finch(processes),
        opts.only
      )

    storm = only(Cases.storm(), opts.only)
    total = length(cases) + length(storm)
    IO.puts("Running #{total} chaos cases, #{opts.concurrency} at a time.")

    run(cases, opts.concurrency, results, opts)
    run(storm, 1, results, opts)

    Report.write(opts.out, opts.report)
    IO.puts("Wrote #{opts.report}")
  end

  defp processes do
    collector = Collector.start()
    opts = Chaos.options()
    log = Path.join([opts.out, "logs", "discovery.log"])

    {peer, _ref, :collector} =
      Peer.start(%{"APPSIGNAL_COLLECTOR_ENDPOINT" => Collector.url(collector)}, log: log)

    try do
      Peer.call(peer, Node, :processes, [])
    after
      Peer.stop(peer)
      Collector.stop(collector)
    end
  end

  defp only(cases, nil), do: cases
  defp only(cases, pattern), do: Enum.filter(cases, &(&1.id =~ Regex.compile!(pattern)))

  defp run(cases, concurrency, results, opts) do
    cases
    |> Task.async_stream(&Case.run(&1, opts),
      max_concurrency: concurrency,
      timeout: :infinity,
      ordered: false
    )
    |> Enum.each(fn {:ok, result} ->
      File.write!(results, Jason.encode!(result) <> "\n", [:append])
      IO.puts("#{Report.verdict(result)}  #{result.id}")
    end)
  end
end
