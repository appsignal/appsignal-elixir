# The Elixir and OTP versions CI tests on, and the dependency sets in
# test/deps it tests each of them with. `elixir script/generate_ci.exs`
# writes .github/workflows/ci.yaml from this file.
[
  # The support policy: the newest Elixir, in the first row, runs on every
  # OTP version that has not reached its end of life, and every Elixir
  # version that has not reached its end of life runs on the newest OTP
  # version it supports. A version no row tests is not supported, so the
  # Elixir requirement in mix.exs and the oldest OTP version supported
  # follow the oldest rows here. `elixir` is the version as erlef/setup-beam
  # takes it. The lint jobs run on the newest Elixir, with the first OTP
  # version in its row.
  elixir: [
    [elixir: "1.20", otp: ["29", "28", "27"]],
    [elixir: "1.19", otp: ["28"]],
    [elixir: "1.18", otp: ["27"]],
    [elixir: "1.17", otp: ["27"]],
    [elixir: "1.16", otp: ["26"]],
    [elixir: "1.15", otp: ["26"]],
    [elixir: "1.14", otp: ["26"]]
  ],

  # Each dependency set, a file in test/deps other than all.exs, runs on every
  # Elixir and OTP version above, except the ones it excludes here by Elixir
  # or OTP requirement. A set that does not install cleanly on a version is
  # excluded there, rather than capping its dependencies, unless that would
  # leave the set's libraries untested on that version.
  exclude: [
    # Plug 1.20 needs Elixir 1.15.
    plug: [elixir: "< 1.15"],
    # Phoenix 1.8 needs Elixir 1.15.
    phoenix: [elixir: "< 1.15"],
    # HTTPoison 3 depends on hackney 4, which needs OTP 27.
    httpoison: [otp: "< 27"]
  ],

  # The sets that also run in collector mode, as their `-collector` variant,
  # which adds the OpenTelemetry packages in test/deps/shared/collector.exs,
  # on the versions the set runs on. `none` runs with those packages only.
  collector: ["none", "ecto", "oban"],

  # The sets whose test jobs also run the release tests, which build
  # test/release as a release and boot it: none, which boots in agent mode,
  # and none-collector, which boots in collector mode. The other sets add
  # libraries AppSignal integrates with, which do not change how it boots.
  release: ["none", "none-collector"]
]
