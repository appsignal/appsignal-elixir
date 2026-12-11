defmodule AppsignalTest.Modes do
  @moduledoc """
  Tests for AppSignal's two modes: sending its data to the agent through the
  extension, and sending it to a collector through OpenTelemetry.

  For an invariant, whose action and assertions are the same in both modes,
  `test_in_both_modes/3` defines the test once for each mode:

      use AppsignalTest.Modes

      test_in_both_modes "returns :ok" do
        assert Appsignal.set_gauge("gauge", 1) == :ok
      end

  The tests are named after the given name, followed by "in agent mode" or
  "in collector mode", take the given context like `ExUnit.Case.test/3`,
  carry the tags set with `@tag` before the call, as well as `mode: :agent`
  or `mode: :collector`, and start their mode before the body runs.

  Where the modes behave differently, write a test for each mode under a
  `describe`, which starts its mode at the top of its body:

      describe "setting a gauge" do
        test "in agent mode" do
          AgentMode.start()
          Appsignal.set_gauge("gauge", 1)

          assert [{:set_gauge, "gauge", 1.0, _tags}] = Appsignal.Test.Nif.metrics()
        end

        @tag mode: :collector
        test "in collector mode" do
          CollectorMode.start()
          Appsignal.set_gauge("gauge", 1)

          assert %{"gauge" => {:gauge, _data}} = CollectorMode.metrics()
        end
      end

  A collector mode test needs the OpenTelemetry packages, which only some
  dependency sets install. The test helpers exclude the tests tagged with
  `mode: :collector` where they are missing, with `excludes/0`.
  """

  defmacro __using__(_opts) do
    quote do
      import AppsignalTest.Modes, only: [test_in_both_modes: 2, test_in_both_modes: 3]
      alias AppsignalTest.{AgentMode, CollectorMode}
    end
  end

  defmacro test_in_both_modes(name, context \\ quote(do: _context), do: body) do
    tests =
      for {mode, start} <- [
            agent: AppsignalTest.AgentMode,
            collector: AppsignalTest.CollectorMode
          ] do
        quote do
          Enum.each(@appsignal_mode_tags, &Module.put_attribute(__MODULE__, :tag, &1))
          @tag mode: unquote(mode)
          test "#{unquote(name)} in #{unquote(mode)} mode", unquote(context) do
            unquote(start).start()
            unquote(body)
          end
        end
      end

    quote do
      @appsignal_mode_tags Module.delete_attribute(__MODULE__, :tag) || []
      unquote_splicing(tests)
    end
  end

  @doc """
  The tags the test helpers exclude: the collector mode tests, where the
  OpenTelemetry packages are not installed through appsignal_opentelemetry.
  """
  def excludes do
    if Appsignal.Dependencies.present?(:appsignal_opentelemetry), do: [], else: [mode: :collector]
  end
end
