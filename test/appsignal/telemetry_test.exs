defmodule Appsignal.TelemetryTest do
  use ExUnit.Case, async: true
  alias Appsignal.Telemetry

  describe "correlated spans" do
    test "are taken by their context" do
      Telemetry.put_correlated_span(:handler, :first, :first_span)
      Telemetry.put_correlated_span(:handler, :second, :second_span)

      assert Telemetry.take_correlated_span(:handler, :first) == :first_span
      assert Telemetry.get_correlated_span(:handler, :first) == nil
      assert Telemetry.get_correlated_span(:handler, :second) == :second_span
    end

    test "are nil for a context with no span kept" do
      Telemetry.put_correlated_span(:handler, :first, :span)

      assert Telemetry.take_correlated_span(:handler, :other) == nil
      assert Telemetry.get_correlated_span(:handler, :first) == :span
    end
  end

  describe "stacked spans" do
    test "are taken last in, first out" do
      Telemetry.put_stacked_span(:handler, :outer)
      Telemetry.put_stacked_span(:handler, :inner)

      assert Telemetry.get_stacked_span(:handler) == :inner
      assert Telemetry.take_stacked_span(:handler) == :inner
      assert Telemetry.take_stacked_span(:handler) == :outer
      assert Telemetry.take_stacked_span(:handler) == nil
    end

    test "are all taken at once, newest first, without the starts that kept no span" do
      Telemetry.put_stacked_span(:handler, :outer)
      Telemetry.put_stacked_span(:handler, nil)
      Telemetry.put_stacked_span(:handler, :inner)

      assert Telemetry.take_stacked_spans(:handler) == [:inner, :outer]
      assert Telemetry.take_stacked_spans(:handler) == []
    end

    test "keep a start that kept no span, so that its stop takes nothing" do
      Telemetry.put_stacked_span(:handler, :outer)
      Telemetry.put_stacked_span(:handler, nil)

      assert Telemetry.take_stacked_span(:handler) == nil
      assert Telemetry.get_stacked_span(:handler) == :outer
    end
  end

  test "keeps each handler's spans apart" do
    Telemetry.put_stacked_span(:handler, :span)
    Telemetry.put_correlated_span(:handler, :context, :correlated)

    assert Telemetry.take_stacked_span(:other_handler) == nil
    assert Telemetry.take_correlated_span(:other_handler, :context) == nil
    assert Telemetry.get_stacked_span(:handler) == :span
  end

  describe "spans kept for an event" do
    test "are correlated by the event's telemetry_span_context, under its family" do
      context = %{telemetry_span_context: :context}
      Telemetry.put_span([:library, :request, :start], context, :span)

      assert Telemetry.get_correlated_span([:library, :request], :context) == :span
      assert Telemetry.get_span([:library, :request, :stop], context) == :span
      assert Telemetry.take_span([:library, :request, :exception], context) == :span
      assert Telemetry.get_span([:library, :request, :stop], context) == nil
    end

    test "are stacked under its family for an event without one" do
      Telemetry.put_span([:library, :request, :start], %{}, :span)

      assert Telemetry.get_stacked_span([:library, :request]) == :span
      assert Telemetry.get_span([:library, :request, :stop], %{}) == :span
      assert Telemetry.take_span([:library, :request, :exception], %{}) == :span
      assert Telemetry.get_span([:library, :request, :stop], %{}) == nil
    end

    test "are kept apart per family" do
      Telemetry.put_span([:library, :request, :start], %{}, :request)
      Telemetry.put_span([:library, :request, :body, :start], %{}, :body)

      assert Telemetry.take_span([:library, :request, :stop], %{}) == :request
      assert Telemetry.take_span([:library, :request, :body, :stop], %{}) == :body
    end

    test "are kept under the whole name of an event that is not a span's" do
      Telemetry.put_span([:library, :query], %{}, :span)

      assert Telemetry.get_stacked_span([:library, :query]) == :span
      assert Telemetry.take_span([:library, :query], %{}) == :span
    end
  end

  describe "data kept with a span" do
    test "is read with a stacked span, and goes when it is taken" do
      Telemetry.put_stacked_span(:handler, :outer, %{route: "/outer"})
      Telemetry.put_stacked_span(:handler, :inner, %{route: "/inner"})

      assert Telemetry.get_stacked_span_data(:handler) == %{route: "/inner"}
      assert Telemetry.take_stacked_span(:handler) == :inner
      assert Telemetry.get_stacked_span_data(:handler) == %{route: "/outer"}
      assert Telemetry.take_stacked_span(:handler) == :outer
      assert Telemetry.get_stacked_span_data(:handler) == nil
    end

    test "is read with a correlated span, and goes when it is taken" do
      Telemetry.put_correlated_span(:handler, :context, :span, %{route: "/"})

      assert Telemetry.get_correlated_span_data(:handler, :context) == %{route: "/"}
      assert Telemetry.take_correlated_span(:handler, :context) == :span
      assert Telemetry.get_correlated_span_data(:handler, :context) == nil
    end

    test "is read for an event" do
      Telemetry.put_span([:library, :request, :start], %{}, :span, %{route: "/"})

      assert Telemetry.get_span_data([:library, :request, :stop], %{}) == %{route: "/"}
    end

    test "is empty for a span kept without any" do
      Telemetry.put_stacked_span(:handler, :span)

      assert Telemetry.get_stacked_span_data(:handler) == %{}
    end

    test "goes with every span taken at once" do
      Telemetry.put_stacked_span(:handler, :outer, %{route: "/outer"})
      Telemetry.put_stacked_span(:handler, :inner, %{route: "/inner"})

      assert Telemetry.take_stacked_spans(:handler) == [:inner, :outer]
      assert Telemetry.get_stacked_span_data(:handler) == nil
    end
  end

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

  describe "detach/2" do
    test "detaches the handlers attached for the events" do
      Telemetry.attach(__MODULE__, %{[:appsignal_test, :detach] => &__MODULE__.handle/4})
      Telemetry.detach(__MODULE__, [[:appsignal_test, :detach]])
      :telemetry.execute([:appsignal_test, :detach], %{count: 1}, %{pid: self()})

      refute_received {:handled, [:appsignal_test, :detach], _}
    end

    test "ignores events with no handler attached" do
      assert Telemetry.detach(__MODULE__, [[:appsignal_test, :unattached]]) == [:ok]
    end
  end

  def handle(_event, _measurements, %{raise: true}, _config), do: raise("Handler!")

  def handle(event, measurements, %{pid: pid}, :ok) do
    send(pid, {:handled, event, measurements})
  end

  def send_failure(_event, _measurements, metadata, pid), do: send(pid, {:failure, metadata})
end
