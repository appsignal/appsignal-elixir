defmodule AppsignalTest do
  use ExUnit.Case
  use AppsignalTest.Modes
  import AppsignalTest.Utils
  alias Appsignal.Diagnose.FakeInstallationReport
  alias Appsignal.Test
  alias AppsignalTest.OTLP

  setup do
    {:ok, _} = start_supervised(Appsignal.Test.Tracer)
    {:ok, _} = start_supervised(Appsignal.Test.Nif)
    {:ok, _} = start_supervised(Appsignal.Test.Span)
    {:ok, _} = start_supervised(Appsignal.Test.Monitor)
    {:ok, _} = start_supervised(FakeIO)
    :ets.delete_all_objects(Appsignal.Metrics.Warned)

    fake_installation_report = start_supervised!(FakeInstallationReport)

    [fake_os: start_supervised!(FakeOS), fake_installation_report: fake_installation_report]
  end

  # Build a minimal install report JSON whose arch/target matches FakeOS's default {unix, linux}
  defp matching_install_json do
    arch =
      List.first(
        String.split(to_string(:erlang.system_info(:system_architecture)), "-", parts: 2)
      )

    Jason.encode!(%{"build" => %{"architecture" => "#{arch}-linux", "target" => "linux"}})
  end

  describe "initialize" do
    setup %{fake_installation_report: fake_ir} do
      FakeInstallationReport.update(fake_ir, :install, {:ok, matching_install_json()})
      :ok
    end

    @tag :skip_env_test
    test "prints warning about extension not being loaded" do
      Appsignal.initialize()
      [{:stderr, device_output}] = FakeIO.all()
      output = String.trim(device_output)

      assert output ==
               "[appsignal][ERROR] AppSignal failed to load the extension. Please run the diagnose tool and email us at support@appsignal.com: https://docs.appsignal.com/elixir/command-line/diagnose.html"
    end

    @tag :skip_env_test
    test "prints warning about mismatch extension architecture", %{fake_os: fake_os} do
      FakeOS.update(fake_os, :type, {:unknown, :unknown})
      Appsignal.initialize()
      [{:stderr, device_output}] = FakeIO.all()
      output = String.trim(device_output)

      assert output =~
               ~r{AppSignal NIF was installed for architecture '\w+-\w+', but the current architecture is '\w+-unknown'}
    end
  end

  describe "initialize when the install report JSON is invalid" do
    setup %{fake_installation_report: fake_ir} do
      FakeInstallationReport.update(fake_ir, :install, {:ok, "invalid install report JSON"})
      :ok
    end

    @tag :skip_env_test
    test "logs a parse error and an architecture mismatch" do
      Appsignal.initialize()

      [{:stderr, _architecture_mismatch_error}, {:stderr, report_error}] = FakeIO.all()

      assert report_error =~ ~r{Failed to parse the AppSignal 'install.report' file:}
    end
  end

  describe "initialize when the install report cannot be read" do
    setup %{fake_installation_report: fake_ir} do
      FakeInstallationReport.update(fake_ir, :install, {:error, :eacces})
      :ok
    end

    @tag :skip_env_test
    test "logs a read error and an architecture mismatch" do
      Appsignal.initialize()

      [{:stderr, _architecture_mismatch_error}, {:stderr, report_error}] = FakeIO.all()

      assert report_error =~ ~r{Failed to read the AppSignal 'install.report' file:}
    end
  end

  describe "set_gauge/3" do
    test_in_both_modes "takes integer and float values, with and without tags" do
      assert Appsignal.set_gauge("key", 10.0) == :ok
      assert Appsignal.set_gauge("key", 10) == :ok
      assert Appsignal.set_gauge("key", 10.0, %{:a => "b"}) == :ok
      assert Appsignal.set_gauge("key", 10, %{:a => "b"}) == :ok
    end
  end

  describe "set_gauge/3, called more than once" do
    defp set_gauges do
      Appsignal.set_gauge("gauge", 1.5, %{tag: "value"})
      Appsignal.set_gauge("gauge", 10, %{tag: "value"})
      Appsignal.set_gauge("gauge", -2.0)
    end

    test "in agent mode" do
      AgentMode.start()
      set_gauges()

      assert [
               {:set_gauge, "gauge", 1.5, _},
               {:set_gauge, "gauge", 10.0, _},
               {:set_gauge, "gauge", -2.0, _}
             ] = Test.Nif.metrics("gauge")
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      set_gauges()

      assert Enum.sort(OTLP.points(CollectorMode.metrics()["gauge"])) == [
               {-2.0, %{}},
               {10.0, %{"tag" => "value"}}
             ]
    end
  end

  describe "set_gauge/3, with tags of every type" do
    defp set_gauge_with_tags do
      Appsignal.set_gauge("gauge", 1.0, %{
        :atom => :value,
        "string" => "value",
        :integer => 1,
        :float => 1.5,
        :boolean => true,
        :none => nil,
        :list => ["a", "b"]
      })
    end

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      set_gauge_with_tags()

      assert [{:set_gauge, "gauge", 1.0, {:ok, json}}] = Test.Nif.metrics("gauge")

      assert Jason.decode!(json) == %{
               "atom" => "value",
               "string" => "value",
               "integer" => 1,
               "float" => 1.5,
               "boolean" => true,
               "none" => nil,
               "list" => ["a", "b"]
             }
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      set_gauge_with_tags()

      assert OTLP.points(CollectorMode.metrics()["gauge"]) == [
               {1.0,
                %{
                  "atom" => "value",
                  "string" => "value",
                  "integer" => "1",
                  "float" => "1.5",
                  "boolean" => "true",
                  "none" => ""
                }}
             ]
    end
  end

  describe "increment_counter/3" do
    test_in_both_modes "takes integer and float counts, with and without tags" do
      assert Appsignal.increment_counter("counter") == :ok
      assert Appsignal.increment_counter("counter", 5) == :ok
      assert Appsignal.increment_counter("counter", 5, %{:a => "b"}) == :ok
      assert Appsignal.increment_counter("counter", 5.0) == :ok
      assert Appsignal.increment_counter("counter", 5.0, %{:a => "b"}) == :ok
    end
  end

  describe "increment_counter/3, called more than once" do
    defp increment_counters do
      Appsignal.increment_counter("counter")
      Appsignal.increment_counter("counter", 5, %{tag: "value"})
      Appsignal.increment_counter("counter", -2.5, %{tag: "value"})
    end

    test "in agent mode" do
      AgentMode.start()
      increment_counters()

      assert [
               {:increment_counter, "counter", 1.0, _},
               {:increment_counter, "counter", 5.0, _},
               {:increment_counter, "counter", -2.5, _}
             ] = Test.Nif.metrics("counter")
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      increment_counters()

      assert {:sum, sum} = CollectorMode.metrics()["counter"]
      assert sum.aggregation_temporality == :AGGREGATION_TEMPORALITY_DELTA
      refute sum.is_monotonic

      assert Enum.sort(OTLP.points({:sum, sum})) == [
               {1.0, %{}},
               {2.5, %{"tag" => "value"}}
             ]
    end
  end

  describe "add_distribution_value/3" do
    test_in_both_modes "takes integer and float values, with and without tags" do
      assert Appsignal.add_distribution_value("dist_key", 10.0) == :ok
      assert Appsignal.add_distribution_value("dist_key", 10) == :ok
      assert Appsignal.add_distribution_value("dist_key", 10.0, %{:a => "b"}) == :ok
      assert Appsignal.add_distribution_value("dist_key", 10, %{:a => "b"}) == :ok
    end
  end

  describe "add_distribution_value/3, called more than once" do
    defp add_distribution_values do
      Appsignal.add_distribution_value("distribution", 0.5, %{tag: "value"})
      Appsignal.add_distribution_value("distribution", 10, %{tag: "value"})
    end

    test "in agent mode" do
      AgentMode.start()
      add_distribution_values()

      assert [
               {:add_distribution_value, "distribution", 0.5, _},
               {:add_distribution_value, "distribution", 10.0, _}
             ] = Test.Nif.metrics("distribution")
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      add_distribution_values()

      assert {:histogram, histogram} = CollectorMode.metrics()["distribution"]
      assert histogram.aggregation_temporality == :AGGREGATION_TEMPORALITY_DELTA
      assert [%{count: 2, sum: 10.5, min: 0.5, max: 10.0} = point] = histogram.data_points
      assert OTLP.attributes(point) == %{"tag" => "value"}
    end
  end

  describe "metrics with a name outside AppSignal's naming rules" do
    defp send_metrics_named(name) do
      capture_integration_log(fn ->
        ExUnit.CaptureLog.capture_log(fn ->
          assert Appsignal.increment_counter(name) == :ok
          assert Appsignal.increment_counter(name) == :ok
        end)
      end)
    end

    defp assert_warned_once(log, name) do
      warning =
        "[WARNING] The metric name #{inspect(name)} does not follow AppSignal's metric " <>
          "naming rules, and may not be stored. Metric names are up to 240 lowercase " <>
          "letters, digits, dots and underscores, starting with a letter. See " <>
          "https://docs.appsignal.com/metrics/custom.html#metric-naming"

      assert log =~ warning
      assert length(String.split(log, "The metric name #{inspect(name)}")) == 2
    end

    test "in agent mode" do
      AgentMode.start()
      log = send_metrics_named("Agent Counter")

      assert_warned_once(log, "Agent Counter")

      assert [
               {:increment_counter, "Agent Counter", 1.0, _},
               {:increment_counter, "Agent Counter", 1.0, _}
             ] = Test.Nif.metrics("Agent Counter")
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      log = send_metrics_named("Collector Counter")

      assert_warned_once(log, "Collector Counter")
      assert OTLP.points(CollectorMode.metrics()["Collector Counter"]) == [{2.0, %{}}]
    end
  end

  describe "metrics with a name given as iodata" do
    defp send_metrics_named_as_iodata do
      log =
        capture_integration_log(fn ->
          assert Appsignal.increment_counter(~c"charlist_counter") == :ok
          assert Appsignal.increment_counter(["iodata", ~c"_", "counter"]) == :ok
        end)

      refute log =~ "The metric name"
    end

    test "in agent mode" do
      AgentMode.start()
      send_metrics_named_as_iodata()

      assert [{:increment_counter, "charlist_counter", 1.0, _}] =
               Test.Nif.metrics("charlist_counter")

      assert [{:increment_counter, "iodata_counter", 1.0, _}] =
               Test.Nif.metrics("iodata_counter")
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      send_metrics_named_as_iodata()

      assert %{"charlist_counter" => charlist, "iodata_counter" => iodata} =
               CollectorMode.metrics()

      assert OTLP.points(charlist) == [{1.0, %{}}]
      assert OTLP.points(iodata) == [{1.0, %{}}]
    end
  end

  describe "metrics with a name that is not a string" do
    defp send_metrics_not_named_by_a_string do
      log =
        capture_integration_log(fn ->
          assert Appsignal.set_gauge(:atom_gauge, 1) == :ok
          assert Appsignal.set_gauge(:atom_gauge, 1) == :ok
          assert Appsignal.increment_counter([:not_iodata]) == :ok
          assert Appsignal.add_distribution_value(nil, 1) == :ok
        end)

      assert log =~
               "[WARNING] The metric name :atom_gauge is not a string, so AppSignal drops " <>
                 "its values."

      assert length(String.split(log, "The metric name :atom_gauge")) == 2
      assert log =~ "The metric name [:not_iodata] is not a string"
      assert log =~ "The metric name nil is not a string"
    end

    test "in agent mode" do
      AgentMode.start()
      send_metrics_not_named_by_a_string()

      assert Test.Nif.metrics(:atom_gauge) == []
      assert Test.Nif.metrics([:not_iodata]) == []
      assert Test.Nif.metrics(nil) == []
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      send_metrics_not_named_by_a_string()

      metrics = CollectorMode.metrics()
      refute Enum.any?(["atom_gauge", "not_iodata", "nil", ""], &Map.has_key?(metrics, &1))
    end
  end

  test "sends metrics to the agent without starting OpenTelemetry in agent mode" do
    AgentMode.start()

    assert Appsignal.Metrics.backend() == Appsignal.Metrics.Extension
    assert Process.whereis(Appsignal.Metrics.OpenTelemetry) == nil
    assert Process.whereis(:opentelemetry_experimental_sup) == nil
  end

  test "Agent environment variables" do
    with_env(%{"APPSIGNAL_APP_ENV" => "test"}, fn ->
      Appsignal.Config.initialize()

      until(fn ->
        env = Appsignal.Config.get_system_env()
        assert "test" = env["APPSIGNAL_APP_ENV"]

        config = Application.get_env(:appsignal, :config)
        assert :test = config[:env]
      end)
    end)
  end

  describe "instrument/1" do
    test "delegates to Appsignal.Instrumentation" do
      assert :ok = Appsignal.instrument(fn -> :ok end)
    end
  end

  describe "instrument/2" do
    test "delegates to Appsignal.Instrumentation" do
      assert :ok = Appsignal.instrument("name", fn -> :ok end)
    end
  end

  describe "instrument/3" do
    test "delegates to Appsignal.Instrumentation" do
      assert :ok = Appsignal.instrument("name", "category", fn -> :ok end)
    end
  end

  describe "send_error/2" do
    test "delegates to Appsignal.Instrumentation" do
      assert %Appsignal.Span{} = Appsignal.send_error(%RuntimeError{}, [])
    end
  end

  describe "send_error/3" do
    test "delegates to Appsignal.Instrumentation" do
      assert %Appsignal.Span{} = Appsignal.send_error(:error, %RuntimeError{}, [])
    end
  end

  describe "send_error/4" do
    test "delegates to Appsignal.Instrumentation" do
      assert %Appsignal.Span{} =
               Appsignal.send_error(:error, %RuntimeError{}, [], fn span -> span end)
    end
  end

  describe "set_error/2" do
    test "delegates to Appsignal.Instrumentation" do
      assert Appsignal.set_error(%RuntimeError{}, []) == nil
    end
  end

  describe "set_error/3" do
    test "delegates to Appsignal.Instrumentation" do
      assert Appsignal.set_error(:error, %RuntimeError{}, []) == nil
    end
  end

  describe "configure_integrations/0" do
    setup do
      on_exit(&Appsignal.configure_integrations/0)
    end

    test "detaches the integrations when AppSignal is not active" do
      Appsignal.Ecto.attach(:appsignal, Appsignal.Test.Repo)
      on_exit(fn -> Appsignal.Ecto.detach(:appsignal, Appsignal.Test.Repo) end)
      with_config(%{active: false}, &Appsignal.configure_integrations/0)

      refute {Appsignal.Finch, [:finch, :request, :start]} in handler_ids()
      refute {Appsignal.Ecto, [:appsignal, :test, :repo, :query]} in handler_ids()
    end

    test "detaches an integration that is turned off" do
      with_config(%{instrument_finch: false}, &Appsignal.configure_integrations/0)

      refute {Appsignal.Finch, [:finch, :request, :start]} in handler_ids()
    end

    test "attaches the integrations when AppSignal is active" do
      with_config(%{active: false}, &Appsignal.configure_integrations/0)
      Appsignal.configure_integrations()

      assert {Appsignal.Finch, [:finch, :request, :start]} in handler_ids()
    end
  end

  describe "config_change/3" do
    setup do
      on_exit(&reload/0)
    end

    @tag :skip_env_test_no_nif
    test "detaches the integrations when AppSignal is no longer active" do
      with_config(%{active: false}, &reload/0)

      refute {Appsignal.Finch, [:finch, :request, :start]} in handler_ids()
    end

    @tag :skip_env_test_no_nif
    test "attaches the integrations when AppSignal is active again" do
      with_config(%{active: false}, &reload/0)
      reload()

      assert {Appsignal.Finch, [:finch, :request, :start]} in handler_ids()
    end
  end

  defp reload do
    :ok = Appsignal.config_change([], [], [])
    :ok = Appsignal.Reloader.await()
  end

  defp handler_ids do
    for %{id: id} <- :telemetry.list_handlers([]), do: id
  end
end
