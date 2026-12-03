defmodule AppsignalTest.Runner do
  @moduledoc """
  Runs a script from test/integration/runners in a VM of its own, in test/app
  with the dependency set the tests run with, so that the script starts
  AppSignal as an application does, from configuration in the environment, and
  stops it by stopping that VM.
  """

  @env %{
    "APPSIGNAL_APP_NAME" => "AppSignal runner",
    "APPSIGNAL_APP_ENV" => "test",
    "APPSIGNAL_PUSH_API_KEY" => "00000000-0000-0000-0000-000000000000"
  }

  @doc "The environment every script runs with, which `run/2` adds to."
  def env, do: @env

  @doc """
  Runs `test/integration/runners/<name>.exs` with `env` added to the
  environment, and returns its output and exit status.
  """
  def run(name, env \\ %{}) do
    env =
      @env
      |> Map.merge(env)
      |> Map.merge(%{"MIX_EXS" => "test/app/mix.exs", "MIX_ENV" => "test"})

    script = "test/integration/runners/#{name}.exs"

    System.cmd(
      "mix",
      ["run", "--no-compile", "--no-deps-check", "--no-start", script],
      env: Map.to_list(env),
      stderr_to_stdout: true
    )
  end
end
