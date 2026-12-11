defmodule AppsignalTest do
  use ExUnit.Case
  import AppsignalTest.Utils
  alias Appsignal.Diagnose.FakeInstallationReport
  alias Appsignal.Test

  setup do
    {:ok, _} = start_supervised(Appsignal.Test.Tracer)
    {:ok, _} = start_supervised(Appsignal.Test.Nif)
    {:ok, _} = start_supervised(Appsignal.Test.Span)
    {:ok, _} = start_supervised(Appsignal.Test.Monitor)
    {:ok, _} = start_supervised(FakeIO)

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

  test "set gauge" do
    assert Appsignal.set_gauge("key", 10.0) == :ok
    assert Appsignal.set_gauge("key", 10) == :ok
    assert Appsignal.set_gauge("key", 10.0, %{:a => "b"}) == :ok
    assert Appsignal.set_gauge("key", 10, %{:a => "b"}) == :ok

    assert [
             {:set_gauge, "key", 10.0, _},
             {:set_gauge, "key", 10.0, _},
             {:set_gauge, "key", 10.0, _},
             {:set_gauge, "key", 10.0, _}
           ] = Test.Nif.metrics("key")
  end

  test "increment counter" do
    assert Appsignal.increment_counter("counter") == :ok
    assert Appsignal.increment_counter("counter", 5) == :ok
    assert Appsignal.increment_counter("counter", 5, %{:a => "b"}) == :ok
    assert Appsignal.increment_counter("counter", 5.0) == :ok
    assert Appsignal.increment_counter("counter", 5.0, %{:a => "b"}) == :ok

    assert [
             {:increment_counter, "counter", 1.0, _},
             {:increment_counter, "counter", 5.0, _},
             {:increment_counter, "counter", 5.0, _},
             {:increment_counter, "counter", 5.0, _},
             {:increment_counter, "counter", 5.0, _}
           ] = Test.Nif.metrics("counter")
  end

  test "add distribution value" do
    assert Appsignal.add_distribution_value("dist_key", 10.0) == :ok
    assert Appsignal.add_distribution_value("dist_key", 10) == :ok
    assert Appsignal.add_distribution_value("dist_key", 10.0, %{:a => "b"}) == :ok
    assert Appsignal.add_distribution_value("dist_key", 10, %{:a => "b"}) == :ok

    assert [
             {:add_distribution_value, "dist_key", 10.0, _},
             {:add_distribution_value, "dist_key", 10.0, _},
             {:add_distribution_value, "dist_key", 10.0, _},
             {:add_distribution_value, "dist_key", 10.0, _}
           ] = Test.Nif.metrics("dist_key")
  end

  @tag :skip_env_test_no_nif
  test "encodes the tags of a metric as extension data" do
    Appsignal.set_gauge("key", 10, %{:a => "b"})
    Appsignal.increment_counter("counter", 5, %{:a => "b"})
    Appsignal.add_distribution_value("dist_key", 10, %{})

    assert [{:set_gauge, "key", 10.0, {:ok, ~c"{\"a\":\"b\"}"}}] = Test.Nif.metrics("key")

    assert [{:increment_counter, "counter", 5.0, {:ok, ~c"{\"a\":\"b\"}"}}] =
             Test.Nif.metrics("counter")

    assert [{:add_distribution_value, "dist_key", 10.0, {:ok, ~c"{}"}}] =
             Test.Nif.metrics("dist_key")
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
