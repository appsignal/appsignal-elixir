unless Code.ensure_loaded?(Appsignal.Agent) do
  {_, _} = Code.eval_file("agent.exs")
end

:error_logger.tty(false)

excludes =
  [String.to_atom("skip_env_#{Mix.env()}"), pending: true] ++ AppsignalTest.Modes.excludes()

ExUnit.start(exclude: excludes)
