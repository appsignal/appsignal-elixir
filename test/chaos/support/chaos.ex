defmodule AppsignalTest.Chaos do
  @moduledoc """
  Options and helpers shared by the chaos tests, which break AppSignal's
  collector-mode supervision tree on purpose, each case in a VM of its own,
  and record what happens. Run them with script/chaos.

  The options come from the environment:

    * `CHAOS_OUT`: the directory for results and logs (`tmp/chaos`).
    * `CHAOS_REPORT`: the failure-mode table to write
      (`<CHAOS_OUT>/failure-modes.md`).
    * `CHAOS_ONLY`: a regular expression; only cases whose id matches run.
    * `CHAOS_CONCURRENCY`: how many cases run at once (4).
    * `CHAOS_SCALE`: how many times shorter the keeper waits than in
      production (10).
    * `CHAOS_LOOP_SECONDS`: how long a repeated kill lasts (30).
    * `CHAOS_SUSPEND_SECONDS`: how long a suspension lasts (10).
    * `CHAOS_FINCH`: the version of Finch to run with, read by test/app/mix.exs
      (the newest that AppSignal's requirement allows).
  """

  def options do
    out = System.get_env("CHAOS_OUT", "tmp/chaos")

    %{
      out: out,
      report: System.get_env("CHAOS_REPORT", Path.join(out, "failure-modes.md")),
      only: System.get_env("CHAOS_ONLY"),
      concurrency: integer("CHAOS_CONCURRENCY", 4),
      scale: integer("CHAOS_SCALE", 10),
      loop_ms: integer("CHAOS_LOOP_SECONDS", 30) * 1_000,
      interval_ms: 100,
      suspend_ms: integer("CHAOS_SUSPEND_SECONDS", 10) * 1_000,
      collector_fault_ms: 20_000,
      recovery_ms: 60_000,
      stop_ms: 30_000
    }
  end

  defp integer(name, default) do
    case System.get_env(name) do
      nil -> default
      "" -> default
      value -> String.to_integer(value)
    end
  end

  @doc """
  The OTP version the results are recorded under, with the Finch version when
  `CHAOS_FINCH` chose one.
  """
  def otp do
    case System.get_env("CHAOS_FINCH") do
      nil -> System.otp_release()
      finch -> "#{System.otp_release()}, Finch #{finch}"
    end
  end

  @doc "`otp/0` as it reads in a file name."
  def otp_slug, do: String.replace(otp(), ~r/\W+/, "-")

  @doc """
  Calls `fun` until it returns a truthy value or `timeout` milliseconds
  passed. Returns `{:ok, milliseconds}` with how long that took, or
  `:timeout`.
  """
  def until(fun, timeout) do
    started = System.monotonic_time(:millisecond)
    until(fun, started, started + timeout)
  end

  defp until(fun, started, deadline) do
    now = System.monotonic_time(:millisecond)

    cond do
      fun.() ->
        {:ok, now - started}

      now >= deadline ->
        :timeout

      true ->
        Process.sleep(20)
        until(fun, started, deadline)
    end
  end
end
