defmodule Appsignal.Metrics.OpenTelemetryTest do
  use ExUnit.Case
  import AppsignalTest.Utils, only: [capture_integration_log: 1, until: 1, with_config: 2]
  alias Appsignal.Metrics.OpenTelemetry, as: Backend
  alias AppsignalTest.{CollectorMode, OTLP}

  @moduletag mode: :collector

  setup do
    # The probes set gauges, which would be recorded too.
    :ok = :sys.suspend(Appsignal.Probes)
    on_exit(fn -> :sys.resume(Appsignal.Probes) end)
  end

  test "reports a gauge once for every value set" do
    CollectorMode.start()
    Backend.set_gauge("gauge", 1.0, %{})
    assert %{"gauge" => _gauge} = CollectorMode.metrics()
    assert CollectorMode.metrics() == %{}
  end

  test "reports a gauge only with the tags it was set with since the last export" do
    CollectorMode.start()
    Backend.set_gauge("gauge", 1.0, %{"host" => "a"})
    Backend.set_gauge("gauge", 2.0, %{"host" => "b"})
    assert %{"gauge" => {:gauge, _data} = first} = CollectorMode.metrics()
    Backend.set_gauge("gauge", 3.0, %{"host" => "a"})
    assert %{"gauge" => second} = CollectorMode.metrics()

    assert Enum.sort(OTLP.points(first)) == [{1.0, %{"host" => "a"}}, {2.0, %{"host" => "b"}}]
    assert OTLP.points(second) == [{3.0, %{"host" => "a"}}]
  end

  defp meter do
    scope = :opentelemetry.instrumentation_scope("appsignal_test", "0.0.0", :undefined)
    :otel_meter_provider.get_meter(scope)
  end

  test "exports the additions to an OpenTelemetry counter since the last export" do
    CollectorMode.start()
    meter = meter()
    :otel_meter.create_counter(meter, :counter, %{})
    :otel_counter.add(:otel_ctx.get_current(), meter, :counter, 2, %{})
    assert %{"counter" => {:sum, first}} = CollectorMode.metrics()
    :otel_counter.add(:otel_ctx.get_current(), meter, :counter, 2, %{})
    assert %{"counter" => {:sum, second}} = CollectorMode.metrics()

    assert %{aggregation_temporality: :AGGREGATION_TEMPORALITY_DELTA} = first
    assert %{aggregation_temporality: :AGGREGATION_TEMPORALITY_DELTA} = second
    assert OTLP.points({:sum, first}) == [{2, %{}}]
    assert OTLP.points({:sum, second}) == [{2, %{}}]
  end

  test "exports the additions to an OpenTelemetry up-down counter since the last export" do
    CollectorMode.start()
    meter = meter()
    :otel_meter.create_updown_counter(meter, :updown_counter, %{})
    :otel_updown_counter.add(:otel_ctx.get_current(), meter, :updown_counter, 2, %{})
    assert %{"updown_counter" => {:sum, first}} = CollectorMode.metrics()
    :otel_updown_counter.add(:otel_ctx.get_current(), meter, :updown_counter, -3, %{})
    assert %{"updown_counter" => {:sum, second}} = CollectorMode.metrics()

    assert %{aggregation_temporality: :AGGREGATION_TEMPORALITY_DELTA} = first
    assert %{aggregation_temporality: :AGGREGATION_TEMPORALITY_DELTA} = second
    assert OTLP.points({:sum, first}) == [{2, %{}}]
    assert OTLP.points({:sum, second}) == [{-3, %{}}]
  end

  test "exports the values recorded in an OpenTelemetry histogram since the last export" do
    CollectorMode.start()
    meter = meter()
    :otel_meter.create_histogram(meter, :histogram, %{})
    :otel_histogram.record(:otel_ctx.get_current(), meter, :histogram, 5, %{})
    assert %{"histogram" => {:histogram, first}} = CollectorMode.metrics()
    :otel_histogram.record(:otel_ctx.get_current(), meter, :histogram, 7, %{})
    assert %{"histogram" => {:histogram, second}} = CollectorMode.metrics()

    assert %{
             aggregation_temporality: :AGGREGATION_TEMPORALITY_DELTA,
             data_points: [%{count: 1, sum: 5}]
           } = first

    assert %{
             aggregation_temporality: :AGGREGATION_TEMPORALITY_DELTA,
             data_points: [%{count: 1, sum: 7}]
           } = second
  end

  test "exports the change in an OpenTelemetry observable counter since the last export" do
    CollectorMode.start()
    total = start_supervised!({Agent, fn -> 3 end})
    observe = fn total -> [{Agent.get(total, & &1), %{}}] end
    :otel_meter.create_observable_counter(meter(), :observable_counter, observe, total, %{})
    assert %{"observable_counter" => {:sum, first}} = CollectorMode.metrics()
    Agent.update(total, &(&1 + 2))
    assert %{"observable_counter" => {:sum, second}} = CollectorMode.metrics()

    assert %{aggregation_temporality: :AGGREGATION_TEMPORALITY_DELTA} = first
    assert %{aggregation_temporality: :AGGREGATION_TEMPORALITY_DELTA} = second
    assert OTLP.points({:sum, first}) == [{3, %{}}]
    assert OTLP.points({:sum, second}) == [{2, %{}}]
  end

  test "exports the change in an OpenTelemetry observable up-down counter since the last export" do
    CollectorMode.start()
    total = start_supervised!({Agent, fn -> 3 end})
    observe = fn total -> [{Agent.get(total, & &1), %{}}] end

    :otel_meter.create_observable_updowncounter(
      meter(),
      :observable_updown_counter,
      observe,
      total,
      %{}
    )

    assert %{"observable_updown_counter" => {:sum, first}} = CollectorMode.metrics()
    Agent.update(total, &(&1 - 5))
    assert %{"observable_updown_counter" => {:sum, second}} = CollectorMode.metrics()

    assert %{aggregation_temporality: :AGGREGATION_TEMPORALITY_DELTA} = first
    assert %{aggregation_temporality: :AGGREGATION_TEMPORALITY_DELTA} = second
    assert OTLP.points({:sum, first}) == [{3, %{}}]
    assert OTLP.points({:sum, second}) == [{-5, %{}}]
  end

  test "exports the values an OpenTelemetry observable gauge observes at each export" do
    CollectorMode.start()
    value = start_supervised!({Agent, fn -> 3 end})
    observe = fn value -> [{Agent.get(value, & &1), %{}}] end
    :otel_meter.create_observable_gauge(meter(), :observable_gauge, observe, value, %{})
    assert %{"observable_gauge" => {:gauge, _data} = first} = CollectorMode.metrics()
    Agent.update(value, fn _value -> 1 end)
    assert %{"observable_gauge" => second} = CollectorMode.metrics()

    assert OTLP.points(first) == [{3, %{}}]
    assert OTLP.points(second) == [{1, %{}}]
  end

  test "replaces bytes that are not UTF-8 in tags" do
    CollectorMode.start()
    Backend.set_gauge("gauge", 1.0, %{<<"key", 0xFF>> => <<"value", 0xFF>>})
    Backend.increment_counter("counter", 1.0, %{})

    assert %{"gauge" => gauge, "counter" => _counter} = CollectorMode.metrics()
    assert OTLP.points(gauge) == [{1.0, %{"key�" => "value�"}}]
  end

  test "records a metric with a name outside OpenTelemetry's instrument name syntax" do
    CollectorMode.start()

    ExUnit.CaptureLog.capture_log(fn ->
      assert Backend.increment_counter("1 metric", 1.0, %{}) == :ok
    end)

    assert OTLP.points(CollectorMode.metrics()["1 metric"]) == [{1.0, %{}}]
  end

  test "ignores a metric name that is too long or not UTF-8" do
    CollectorMode.start()

    assert Backend.increment_counter(String.duplicate("a", 256), 1.0, %{}) == :ok
    assert Backend.set_gauge(<<"gauge", 0xFF>>, 1.0, %{}) == :ok
    assert CollectorMode.metrics() == %{}
  end

  test "ignores a metric name used for another kind of metric, and warns once" do
    CollectorMode.start()

    log =
      capture_integration_log(fn ->
        Backend.increment_counter("metric", 1.0, %{})
        Backend.set_gauge("metric", 5.0, %{})
        Backend.add_distribution_value("metric", 5.0, %{})
        Backend.set_gauge("metric", 6.0, %{})
      end)

    assert %{"metric" => {:sum, _sum} = counter} = CollectorMode.metrics()
    assert OTLP.points(counter) == [{1.0, %{}}]

    assert log =~
             "[WARNING] The metric `metric` is already a counter in collector mode, so " <>
               "AppSignal drops the gauge values sent with that name."

    assert length(String.split(log, "The metric `metric` is already")) == 2
  end

  # Another process can create an instrument with the same name between the
  # lookup of the instrument and its creation.
  test "records only into an instrument of its own kind that another process created" do
    CollectorMode.start()
    version = to_string(Application.spec(:appsignal, :vsn))
    scope = :opentelemetry.instrumentation_scope("appsignal-helpers", version, :undefined)
    :otel_meter.create_histogram(:otel_meter_provider.get_meter(scope), :metric, %{})

    Backend.increment_counter("metric", 1.0, %{})
    Backend.set_gauge("metric", 1.0, %{})
    Backend.add_distribution_value("metric", 5.0, %{})

    assert %{"metric" => {:histogram, %{data_points: [point]}}} = CollectorMode.metrics()
    assert %{count: 1, sum: 5.0} = point
  end

  test "records nothing when AppSignal is not active" do
    CollectorMode.start()

    with_config(%{active: false}, fn ->
      Backend.set_gauge("gauge", 1.0, %{})
      Backend.increment_counter("counter", 1.0, %{})
      Backend.add_distribution_value("distribution", 1.0, %{})
    end)

    assert CollectorMode.metrics() == %{}
  end

  test "ignores metrics while OpenTelemetry is stopped" do
    CollectorMode.start()
    Backend.increment_counter("counter", 1.0, %{})
    CollectorMode.stop()
    CollectorMode.metrics()

    assert Backend.set_gauge("gauge", 1.0, %{}) == :ok
    assert Backend.increment_counter("counter", 1.0, %{}) == :ok
    assert Backend.add_distribution_value("distribution", 1.0, %{}) == :ok
    assert CollectorMode.metrics() == %{}
  end

  test "records metrics again after the meter provider stops" do
    CollectorMode.start()
    recorder = Process.whereis(Backend)
    meter_provider = Process.whereis(:otel_meter_provider_global)
    Backend.increment_counter("counter", 1.0, %{})
    Backend.set_gauge("gauge", 1.0, %{})

    ExUnit.CaptureLog.capture_log(fn ->
      Process.exit(meter_provider, :kill)

      until(fn ->
        assert Process.whereis(:otel_meter_provider_global) not in [nil, meter_provider]
        assert [_reader] = :otel_meter_server.get_readers()
      end)
    end)

    Backend.increment_counter("counter", 2.0, %{})
    Backend.set_gauge("gauge", 2.0, %{})

    assert %{"counter" => counter, "gauge" => gauge} = CollectorMode.metrics()
    assert OTLP.points(counter) == [{2.0, %{}}]
    assert OTLP.points(gauge) == [{2.0, %{}}]
    assert Process.whereis(Backend) == recorder
    assert Appsignal.OpenTelemetry.mode() == :collector
  end

  test "exports the metrics it holds when OpenTelemetry stops" do
    CollectorMode.start()
    Backend.increment_counter("counter", 1.0, %{})
    Backend.set_gauge("gauge", 1.0, %{})
    log = capture_integration_log(&CollectorMode.stop/0)

    assert %{"counter" => counter, "gauge" => gauge} = CollectorMode.metrics()
    assert OTLP.points(counter) == [{1.0, %{}}]
    assert OTLP.points(gauge) == [{1.0, %{}}]
    refute log =~ "OpenTelemetry stopped"
  end

  test "records metrics again after OpenTelemetry restarts" do
    CollectorMode.start()
    Backend.increment_counter("counter", 1.0, %{})
    CollectorMode.stop()
    CollectorMode.metrics()
    CollectorMode.start()

    Backend.increment_counter("counter", 2.0, %{})
    Backend.set_gauge("gauge", 2.0, %{})

    assert %{"counter" => counter, "gauge" => gauge} = CollectorMode.metrics()
    assert OTLP.points(counter) == [{2.0, %{}}]
    assert OTLP.points(gauge) == [{2.0, %{}}]
  end
end
