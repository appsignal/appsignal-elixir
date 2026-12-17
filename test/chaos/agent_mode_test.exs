defmodule AppsignalTest.Chaos.AgentModeTest do
  use ExUnit.Case

  alias AppsignalTest.Chaos
  alias AppsignalTest.Chaos.Peer

  @moduletag :chaos
  @moduletag timeout: :infinity

  test "runs AppSignal's processes and nothing of OpenTelemetry in agent mode" do
    opts = Chaos.options()
    File.mkdir_p!(opts.out)
    log = Path.join([opts.out, "logs", "agent-mode.log"])
    {peer, _ref, mode} = Peer.start(%{}, log: log)

    try do
      assert mode == :agent

      children =
        for {id, child, type, _modules} <-
              Peer.call(peer, Supervisor, :which_children, [Appsignal.Supervisor]),
            do: %{id: inspect(id), running: is_pid(child), type: type}

      observed = %{
        children: children,
        registered: opentelemetry(Peer.call(peer, Process, :registered, [])),
        applications:
          for(
            {app, _, _} <- Peer.call(peer, Application, :started_applications, []),
            String.starts_with?(Atom.to_string(app), "opentelemetry"),
            app != :opentelemetry_api,
            do: app
          ),
        persistent_terms:
          for(
            {key, _value} <- Peer.call(peer, :persistent_term, :get, []),
            inspect(key) =~ ~r/otel|opentelemetry/,
            do: inspect(key)
          ),
        ets_tables:
          opentelemetry(for table <- Peer.call(peer, :ets, :all, []), do: table_name(peer, table))
      }

      File.write!(
        Path.join(opts.out, "agent-otp#{System.otp_release()}.json"),
        Jason.encode!(observed, pretty: true)
      )

      assert children == [
               %{id: "AppsignalFinch", running: true, type: :worker},
               %{id: "Appsignal.CheckIn.Scheduler", running: true, type: :worker},
               %{id: "Appsignal.Probes", running: true, type: :worker},
               %{id: "Appsignal.Monitor", running: true, type: :worker},
               %{id: "Appsignal.Tracer", running: true, type: :worker},
               %{id: "Appsignal.OpenTelemetry.Keeper", running: false, type: :worker},
               %{id: "Appsignal.OpenTelemetry.SDK", running: false, type: :supervisor},
               %{id: "Appsignal.Reloader", running: true, type: :worker}
             ]

      assert observed.registered == []
      assert observed.applications == []
      assert observed.persistent_terms == []
      assert observed.ets_tables == []
    after
      Peer.stop(peer)
    end
  end

  defp opentelemetry(names) do
    Enum.filter(names, &(to_string(&1) =~ ~r/^:?(otel|opentelemetry)/))
  end

  defp table_name(peer, table) do
    case Peer.call(peer, :ets, :info, [table, :name]) do
      name when is_atom(name) -> inspect(name)
      _ -> ""
    end
  end
end
