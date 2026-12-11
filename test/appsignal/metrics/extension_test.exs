defmodule Appsignal.Metrics.ExtensionTest do
  use ExUnit.Case
  alias Appsignal.FakeNif
  alias Appsignal.Metrics.Extension

  @tags %{:atom => "value", "string" => 1, :float => 1.5, :boolean => true, nil => nil}

  setup do
    start_supervised!(FakeNif)
    :ok
  end

  defp metric_calls(name) do
    for {_function, ^name, _value, _tags} = call <- FakeNif.metrics(), do: call
  end

  test "sets a gauge" do
    assert Extension.set_gauge("gauge", 10.0, %{}) == :ok
    assert Extension.set_gauge("gauge", -10.0, @tags) == :ok

    assert [{:set_gauge, "gauge", 10.0, _}, {:set_gauge, "gauge", -10.0, _}] =
             metric_calls("gauge")
  end

  test "increments a counter" do
    assert Extension.increment_counter("counter", 1.0, %{}) == :ok
    assert Extension.increment_counter("counter", -5.0, @tags) == :ok

    assert [{:increment_counter, "counter", 1.0, _}, {:increment_counter, "counter", -5.0, _}] =
             metric_calls("counter")
  end

  test "adds a distribution value" do
    assert Extension.add_distribution_value("distribution", 10.0, %{}) == :ok
    assert Extension.add_distribution_value("distribution", 0.5, @tags) == :ok

    assert [
             {:add_distribution_value, "distribution", 10.0, _},
             {:add_distribution_value, "distribution", 0.5, _}
           ] = metric_calls("distribution")
  end
end
