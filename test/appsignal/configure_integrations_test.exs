defmodule Appsignal.ConfigureIntegrationsTest do
  use ExUnit.Case
  import AppsignalTest.Utils

  describe "configure_integrations/0" do
    setup do
      on_exit(&Appsignal.configure_integrations/0)
    end

    test "detaches the integrations when AppSignal is not active" do
      Appsignal.Ecto.attach(:appsignal, Appsignal.Test.RepoOne)
      on_exit(fn -> Appsignal.Ecto.detach(:appsignal, Appsignal.Test.RepoOne) end)
      with_config(%{active: false}, &Appsignal.configure_integrations/0)

      refute {Appsignal.Finch, [:finch, :request, :start]} in handler_ids()
      refute {Appsignal.Ecto, [:appsignal, :test, :repo_one, :query]} in handler_ids()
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
      on_exit(&Appsignal.configure_integrations/0)
    end

    test "configures the integrations again" do
      with_config(%{instrument_finch: false}, &reload/0)

      refute {Appsignal.Finch, [:finch, :request, :start]} in handler_ids()
    end
  end

  # `config_change/3` reloads the configuration in a process it spawns, and
  # returns without waiting for it.
  defp reload do
    before = Process.list()
    :ok = Appsignal.config_change([], [], [])

    for pid <- Process.list() -- before,
        Process.info(pid, :initial_call) == {:initial_call, {:erlang, :apply, 2}} do
      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, :process, ^pid, _reason}, 5_000
    end
  end

  defp handler_ids do
    for %{id: id} <- :telemetry.list_handlers([]), do: id
  end
end
