# Evaluated in the release test/release builds, once it has booted, by
# test/chaos/release_test.exs. Kills the process CHAOS_TARGET names (keeper,
# sdk, opentelemetry or finch; none kills nothing) CHAOS_TIMES times, each
# time once its supervisor replaced it, or every 100 ms for CHAOS_LOOP_MS
# milliseconds, and prints what it did on lines starting with "chaos:". With
# CHAOS_CHECKIN_MS set, it sends a cron check-in that often meanwhile, and
# with CHAOS_DELAY_MS set, it waits that long before the first kill.
path =
  case System.fetch_env!("CHAOS_TARGET") do
    "keeper" -> [Appsignal.OpenTelemetry.Keeper]
    "sdk" -> [Appsignal.OpenTelemetry.SDK]
    "opentelemetry" -> [Appsignal.OpenTelemetry.SDK, :opentelemetry]
    "finch" -> [AppsignalFinch]
    "none" -> nil
  end

case System.get_env("CHAOS_CHECKIN_MS") do
  nil ->
    :ok

  every ->
    spawn(fn ->
      Stream.repeatedly(fn ->
        Appsignal.CheckIn.cron("chaos")
        Process.sleep(String.to_integer(every))
      end)
      |> Stream.run()
    end)
end

Process.sleep(String.to_integer(System.get_env("CHAOS_DELAY_MS", "0")))

find = fn ->
  Enum.reduce_while(path || [:none], Appsignal.Supervisor, fn id, supervisor ->
    children =
      try do
        Supervisor.which_children(supervisor)
      catch
        :exit, _reason -> []
      end

    case List.keyfind(children, id, 0) do
      {^id, pid, _type, _modules} when is_pid(pid) -> {:cont, pid}
      _ -> {:halt, nil}
    end
  end)
end

await_new = fn old ->
  Enum.find_value(1..500, fn _ ->
    case find.() do
      pid when is_pid(pid) and pid != old ->
        pid

      _ ->
        Process.sleep(10)
        nil
    end
  end)
end

case System.get_env("CHAOS_TIMES") do
  nil ->
    deadline =
      System.monotonic_time(:millisecond) + String.to_integer(System.fetch_env!("CHAOS_LOOP_MS"))

    kills =
      Enum.reduce_while(Stream.cycle([:tick]), 0, fn :tick, kills ->
        if System.monotonic_time(:millisecond) >= deadline do
          {:halt, kills}
        else
          killed =
            case find.() do
              nil -> 0
              pid -> if Process.exit(pid, :kill), do: 1
            end

          Process.sleep(100)
          {:cont, kills + killed}
        end
      end)

    IO.puts("chaos: killed #{kills} times")

  times ->
    Enum.reduce_while(1..String.to_integer(times), find.(), fn n, pid ->
      Process.exit(pid, :kill)
      IO.puts("chaos: killed #{n} times")

      case await_new.(pid) do
        nil -> {:halt, nil}
        new -> {:cont, new}
      end
    end)
end

sdk = Process.whereis(Appsignal.OpenTelemetry.SDK)

running =
  Enum.find_value(1..1_000, false, fn _ ->
    if Process.whereis(:otel_tracer_provider_global) do
      true
    else
      Process.sleep(100)
      nil
    end
  end)

IO.puts("chaos: done, sdk #{inspect(sdk)}, tracer provider running: #{running}")
