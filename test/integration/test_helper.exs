excludes = [String.to_atom("skip_env_#{Mix.env()}"), :release | AppsignalTest.Modes.excludes()]
ExUnit.start(exclude: excludes)
