# An application that depends on this package, as the applications that
# install it do. Mix compiles a dependency with only its own dependencies on
# the code path, so the package compiles without the libraries in the
# dependency set, and the tests and their support files compile with them.
# Run it from the root of this repository, with script/test, or with:
#
#     MIX_EXS=test/app/mix.exs _APPSIGNAL_TEST_DEPS=phoenix mix test
#
# With _APPSIGNAL_CHAOS=true, as script/chaos sets it, it runs the chaos tests
# in test/chaos instead, with StreamData, in a build of their own for each OTP
# version. CHAOS_FINCH=<version> runs them with that version of Finch.
defmodule AppsignalTest.App.MixProject do
  use Mix.Project

  def project do
    set = System.get_env("_APPSIGNAL_TEST_DEPS", "none")
    chaos? = System.get_env("_APPSIGNAL_CHAOS") == "true"
    finch = System.get_env("CHAOS_FINCH")
    chaos = if finch, do: "chaos-finch#{finch}", else: "chaos"
    deps = if chaos?, do: "#{set}-#{chaos}", else: set
    build = if chaos?, do: "#{set}-#{chaos}-otp#{System.otp_release()}", else: set

    # Read by the package's mix.exs, which leaves out its test support and
    # dependency set when built as a dependency.
    System.put_env("_APPSIGNAL_AS_DEPENDENCY", "true")

    [
      app: :appsignal_test_app,
      version: "0.0.0",
      elixir: "~> 1.14",
      elixirc_paths: ["test/support"] ++ if(chaos?, do: ["test/chaos/support"], else: []),
      test_paths: test_paths(chaos?),
      test_ignore_filters: [
        ~r"^test/integration/(diagnose|runners)/",
        ~r"^test/chaos/(release|support)/"
      ],
      # appsignal_opentelemetry also depends on appsignal, without `env: :test`,
      # so this declaration overrides that one, to build appsignal once, for the
      # tests.
      deps:
        [{:appsignal, path: ".", env: :test, override: true} | dependency_set(set)] ++
          chaos_deps(chaos?, finch),
      lockfile: "deps/app/#{deps}/mix.lock",
      deps_path: "deps/app/#{deps}",
      build_path: "_build/app/#{build}"
    ]
  end

  def application, do: [extra_applications: [:logger]]

  defp chaos_deps(false, _finch), do: []
  defp chaos_deps(true, nil), do: [{:stream_data, "~> 1.1"}]

  defp chaos_deps(true, finch) do
    [{:finch, "== #{finch}", override: true} | chaos_deps(true, nil)]
  end

  defp test_paths(true), do: ["test/chaos"]
  defp test_paths(false), do: ["test/appsignal", "test/mix", "test/integration"]

  defp dependency_set("none"), do: []

  defp dependency_set(set) do
    {deps, _binding} = Code.eval_file("test/deps/#{set}.exs")
    deps
  end
end
