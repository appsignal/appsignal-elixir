defmodule Appsignal.OpenTelemetryTest do
  use ExUnit.Case
  import AppsignalTest.Utils, only: [capture_integration_log: 1]
  alias Appsignal.{Dependencies, OpenTelemetry}

  @endpoint "http://localhost:8099"

  setup do
    start_supervised!(Appsignal.Test.Nif)

    on_exit(fn -> OpenTelemetry.restart(%{}) end)
  end

  defp start(config) do
    log = capture_integration_log(fn -> send(self(), {:mode, OpenTelemetry.start(config)}) end)
    assert_received {:mode, mode}
    assert OpenTelemetry.mode() == mode
    {mode, log}
  end

  defp started?(app) do
    List.keymember?(Application.started_applications(), app, 0)
  end

  describe "without a collector endpoint" do
    test "uses the agent" do
      assert start(%{}) == {:agent, ""}
      assert OpenTelemetry.SDK.start_link() == :ignore
      assert Appsignal.Metrics.backend() == Appsignal.Metrics.Extension
    end

    test "uses the agent with a blank endpoint" do
      assert start(%{collector_endpoint: " "}) == {:agent, ""}
      refute started?(:opentelemetry)
    end
  end

  describe "without the extension" do
    test "uses the agent" do
      Appsignal.Test.Nif.update(Appsignal.Test.Nif, :loaded?, false)

      assert {:agent, log} = start(%{collector_endpoint: @endpoint})

      assert log =~
               "[WARNING] AppSignal is sending its data to the agent instead of the " <>
                 "collector in the `collector_endpoint` option, because the AppSignal " <>
                 "extension is not loaded."
    end
  end

  if Dependencies.present?(:appsignal_opentelemetry) do
    describe "with a collector endpoint" do
      setup do
        on_exit(fn ->
          Application.stop(:opentelemetry)
          Application.stop(:opentelemetry_exporter)
        end)
      end

      test "starts OpenTelemetry and uses the collector" do
        capture_integration_log(fn ->
          send(self(), {:mode, OpenTelemetry.restart(%{collector_endpoint: @endpoint})})
        end)

        assert_received {:mode, :collector}

        assert is_pid(Process.whereis(:opentelemetry_sup))
        assert is_pid(Process.whereis(:opentelemetry_experimental_sup))
        refute started?(:opentelemetry)
        refute started?(:opentelemetry_experimental)
        assert started?(:opentelemetry_exporter)

        for app <- [:opentelemetry_exporter, :opentelemetry_experimental] do
          assert Application.get_env(app, :otlp_endpoint) == @endpoint
          assert Application.get_env(app, :otlp_protocol) == :http_protobuf

          assert Application.get_env(app, :ssl_options)[:cacertfile] ==
                   Appsignal.Config.ca_file_path()
        end
      end

      test "sends metrics through OpenTelemetry" do
        start(%{collector_endpoint: @endpoint})

        assert Appsignal.Metrics.backend() == Appsignal.Metrics.OpenTelemetry
      end

      test "uses the agent when OpenTelemetry was started before AppSignal" do
        {:ok, _} = Application.ensure_all_started(:opentelemetry)

        assert {:agent, log} = start(%{collector_endpoint: @endpoint})

        assert log =~
                 "[WARNING] AppSignal is sending its data to the agent instead of the " <>
                   "collector in the `collector_endpoint` option, because OpenTelemetry " <>
                   "was started before AppSignal."
      end
    end
  else
    @version to_string(Application.spec(:appsignal, :vsn))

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

      test "uses the agent when OpenTelemetry fails to start" do
        load_application(:appsignal_opentelemetry, @version)
        load_application(:opentelemetry, "1.7.0")

        assert {:agent, log} = start(%{collector_endpoint: @endpoint})

        assert log =~
                 "[ERROR] AppSignal is sending its data to the agent instead of the " <>
                   "collector in the `collector_endpoint` option, because OpenTelemetry " <>
                   "failed to start:"
      end
    end
  end
end
