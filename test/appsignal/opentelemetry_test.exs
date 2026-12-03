defmodule Appsignal.OpenTelemetryTest do
  use ExUnit.Case
  import AppsignalTest.Utils, only: [capture_integration_log: 1]
  alias Appsignal.{Dependencies, OpenTelemetry}

  @version to_string(Application.spec(:appsignal, :vsn))
  @endpoint "http://localhost:8099"

  setup do
    start_supervised!(Appsignal.FakeNif)

    on_exit(fn -> OpenTelemetry.start(%{}) end)
  end

  defp start(config) do
    log = capture_integration_log(fn -> send(self(), {:mode, OpenTelemetry.start(config)}) end)
    assert_received {:mode, mode}
    assert OpenTelemetry.mode() == mode
    {mode, log}
  end

  describe "without a collector endpoint" do
    test "uses the agent" do
      assert start(%{}) == {:agent, ""}
    end

    test "uses the agent with a blank endpoint" do
      assert start(%{collector_endpoint: " "}) == {:agent, ""}
    end
  end

  describe "without the extension" do
    test "uses the agent" do
      Appsignal.FakeNif.update(Appsignal.FakeNif, :loaded?, false)

      assert {:agent, log} = start(%{collector_endpoint: @endpoint})

      assert log =~
               "[WARNING] AppSignal is sending its data to the agent instead of the " <>
                 "collector in the `collector_endpoint` option, because the AppSignal " <>
                 "extension is not loaded."
    end
  end

  unless Dependencies.present?(:appsignal_opentelemetry) do
    defp load_application(app, vsn) do
      :ok =
        :application.load(
          {:application, app,
           [
             description: ~c"#{app}",
             vsn: ~c"#{vsn}",
             modules: [],
             registered: [],
             applications: [:kernel, :stdlib]
           ]}
        )

      on_exit(fn ->
        Application.stop(app)
        Application.unload(app)
      end)
    end

    describe "with a collector endpoint" do
      test "uses the collector" do
        load_application(:appsignal_opentelemetry, @version)
        load_application(:opentelemetry, "1.7.0")

        assert start(%{collector_endpoint: @endpoint}) == {:collector, ""}
      end

      test "uses the agent without appsignal_opentelemetry" do
        assert {:agent, log} = start(%{collector_endpoint: @endpoint})

        assert log =~
                 "[WARNING] AppSignal is sending its data to the agent instead of the " <>
                   "collector in the `collector_endpoint` option, because the " <>
                   "appsignal_opentelemetry package is not installed."
      end

      test "uses the agent with another version of appsignal_opentelemetry" do
        load_application(:appsignal_opentelemetry, "0.0.1")
        load_application(:opentelemetry, "1.7.0")

        assert {:agent, log} = start(%{collector_endpoint: @endpoint})

        assert log =~
                 "because appsignal_opentelemetry 0.0.1 is installed, which does not " <>
                   "match appsignal #{@version}."
      end

      test "uses the agent without opentelemetry" do
        load_application(:appsignal_opentelemetry, @version)

        assert {:agent, log} = start(%{collector_endpoint: @endpoint})
        assert log =~ "because the opentelemetry application"
      end

      test "uses the agent when opentelemetry was started before AppSignal" do
        load_application(:appsignal_opentelemetry, @version)
        load_application(:opentelemetry, "1.7.0")
        :ok = Application.start(:opentelemetry)

        assert {:agent, log} = start(%{collector_endpoint: @endpoint})
        assert log =~ "because OpenTelemetry was started before AppSignal."
      end
    end
  end
end
