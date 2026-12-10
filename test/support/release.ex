defmodule AppsignalTest.Release do
  @moduledoc """
  Builds test/release, an application that depends on this package, as a
  release with the dependency set the tests run with, and runs it as
  production does: from the boot script, stopped with SIGTERM.
  """

  alias AppsignalTest.Runner

  @name "appsignal_release_app"

  @doc """
  Builds the release into tmp/release, once per test run, and returns its
  path.
  """
  def build do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        path = Path.expand("tmp/release")
        File.rm_rf!(path)
        env = [{"MIX_ENV", "prod"}, {"MIX_EXS", nil}]
        run("mix", ["deps.get"], env)
        run("mix", ["release", "--path", path], env)
        :persistent_term.put(__MODULE__, path)
        path

      path ->
        path
    end
  end

  @doc """
  The applications in the release at `path`, with the mode its boot script
  starts each in.
  """
  def applications(path) do
    {:ok, [{:release, _name, _erts, applications}]} =
      :file.consult(Path.join(path, "releases/0.0.0/#{@name}.rel"))

    Map.new(applications, fn application -> {elem(application, 0), elem(application, 2)} end)
  end

  @doc """
  Starts the release at `path` with the environment `AppsignalTest.Runner`
  runs scripts with, and `env` added to it. Returns the release's port and
  its output once it printed the mode AppSignal chose and whether the
  OpenTelemetry SDK runs.
  """
  def start(path, env \\ %{}) do
    env =
      Runner.env()
      |> Map.merge(env)
      |> Map.put("RELEASE_DISTRIBUTION", "none")
      |> Enum.map(fn {key, value} -> {String.to_charlist(key), String.to_charlist(value)} end)

    port =
      Port.open({:spawn_executable, Path.join(path, "bin/#{@name}")}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        args: ["start"],
        cd: path,
        env: env
      ])

    {port, receive_until_report(port, "")}
  end

  @doc """
  Stops the release with SIGTERM, as a deployment would. Returns its output
  since `start/2` returned, its exit status and how long it took to stop, in
  milliseconds.
  """
  def stop(port) do
    {:os_pid, pid} = Port.info(port, :os_pid)
    started = System.monotonic_time(:millisecond)
    {_output, 0} = System.cmd("kill", ["-TERM", to_string(pid)])
    {output, status} = receive_until_exit(port, "")
    {output, status, System.monotonic_time(:millisecond) - started}
  end

  defp run(command, args, env) do
    case System.cmd(command, args, cd: "test/release", env: env, stderr_to_stdout: true) do
      {_output, 0} ->
        :ok

      {output, status} ->
        raise "#{command} #{Enum.join(args, " ")} exited with #{status}:\n#{output}"
    end
  end

  defp receive_until_report(port, output) do
    if output =~ ~r/^sdk: \w+$/m do
      output
    else
      receive do
        {^port, {:data, data}} -> receive_until_report(port, output <> data)
        {^port, {:exit_status, status}} -> raise "release exited with #{status}:\n#{output}"
      after
        30_000 -> raise "release did not report its mode:\n#{output}"
      end
    end
  end

  defp receive_until_exit(port, output) do
    receive do
      {^port, {:data, data}} -> receive_until_exit(port, output <> data)
      {^port, {:exit_status, status}} -> {output, status}
    after
      30_000 -> raise "release did not stop:\n#{output}"
    end
  end
end
