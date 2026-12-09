excludes = [String.to_atom("skip_env_#{Mix.env()}"), :release]
ExUnit.start(exclude: excludes)
