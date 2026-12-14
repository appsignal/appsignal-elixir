defmodule AppsignalTest.Chaos.Peer do
  @moduledoc """
  Boots a VM for one chaos case with `:peer`, on this test run's code path and
  configuration, and runs `AppsignalTest.Chaos.Node` there. The VM is not
  distributed: `:peer` talks to it over its standard input and output.
  """

  alias AppsignalTest.{Chaos.Node, Runner}

  @doc """
  Boots a VM with `env` added to the environment `AppsignalTest.Runner` runs
  scripts with, and starts AppSignal in it. Returns the peer, a monitor on it,
  and the mode AppSignal chose.
  """
  def start(env, boot_opts) do
    root = to_string(:code.root_dir())

    paths =
      for path <- :code.get_path(),
          not String.starts_with?(to_string(path), root),
          do: path

    env =
      Runner.env()
      |> Map.put("ERL_CRASH_DUMP_SECONDS", "0")
      |> Map.merge(env)
      |> Enum.map(fn {key, value} -> {String.to_charlist(key), String.to_charlist(value)} end)

    {:ok, peer, _node} =
      :peer.start(%{
        connection: :standard_io,
        args: Enum.flat_map(paths, &[~c"-pa", &1]),
        env: env,
        wait_boot: 30_000
      })

    ref = Process.monitor(peer)
    config = Config.Reader.read!("config/config.exs", env: :test)
    :ok = :peer.call(peer, Application, :put_all_env, [config, [persistent: true]])
    mode = call(peer, Node, :boot, [boot_opts], 60_000)
    {peer, ref, mode}
  end

  @doc """
  Calls `module.function(args)` in the peer's VM, and returns
  `{:error, reason}` when it raises, exits, or does not return in time.
  """
  def call(peer, module, function, args, timeout \\ 30_000) do
    :peer.call(peer, module, function, args, timeout)
  catch
    kind, reason -> {:error, {kind, reason}}
  end

  @doc "Whether the peer's VM still runs and answers."
  def alive?(peer) do
    Process.alive?(peer) and call(peer, :erlang, :node, [], 10_000) == :nonode@nohost
  end

  def stop(peer) do
    :peer.stop(peer)
  catch
    _kind, _reason -> :ok
  end
end
