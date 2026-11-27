defmodule Appsignal.TelemetryTest do
  use ExUnit.Case, async: true
  alias Appsignal.Telemetry

  describe "attach/2" do
    setup do
      :ok =
        :telemetry.attach(
          {__MODULE__, :failures},
          [:appsignal, :handler, :failure],
          &__MODULE__.send_failure/4,
          self()
        )

      on_exit(fn ->
        :telemetry.detach({__MODULE__, :failures})
        :telemetry.detach({__MODULE__, [:appsignal_test, :event]})
      end)
    end

    test "calls the handler with the event" do
      Telemetry.attach(__MODULE__, %{[:appsignal_test, :event] => &__MODULE__.handle/4})
      :telemetry.execute([:appsignal_test, :event], %{count: 1}, %{pid: self()})

      assert_received {:handled, [:appsignal_test, :event], %{count: 1}}
    end

    test "keeps a handler that raises attached, and sends its failure" do
      Telemetry.attach(__MODULE__, %{[:appsignal_test, :event] => &__MODULE__.handle/4})
      :telemetry.execute([:appsignal_test, :event], %{}, %{pid: self(), raise: true})

      assert_received {:failure,
                       %{
                         handler_id: {__MODULE__, [:appsignal_test, :event]},
                         event_name: [:appsignal_test, :event],
                         kind: :error,
                         reason: %RuntimeError{message: "Handler!"},
                         stacktrace: [_ | _]
                       }}

      :telemetry.execute([:appsignal_test, :event], %{count: 2}, %{pid: self()})
      assert_received {:handled, [:appsignal_test, :event], %{count: 2}}
    end
  end

  def handle(_event, _measurements, %{raise: true}, _config), do: raise("Handler!")

  def handle(event, measurements, %{pid: pid}, :ok) do
    send(pid, {:handled, event, measurements})
  end

  def send_failure(_event, _measurements, metadata, pid), do: send(pid, {:failure, metadata})
end
