if Appsignal.Dependencies.present?(:appsignal_opentelemetry) and
     Appsignal.Dependencies.present?(:plug_cowboy) do
  defmodule AppsignalTest.Integration.Collector.MetricsTest do
    use ExUnit.Case
    import AppsignalTest.Collector
    import AppsignalTest.OTLP
    alias AppsignalTest.{HTTPServer, Runner}

    setup do
      start_supervised!(HTTPServer)
      :ok
    end

    test "sends the metrics it holds to the collector when the VM stops" do
      {output, status} =
        Runner.run("metrics", %{"APPSIGNAL_COLLECTOR_ENDPOINT" => HTTPServer.url("")})

      assert status == 0, output
      assert output =~ "mode: collector"

      metrics = Map.new(metrics(metric_exports()))

      assert {:gauge, %{data_points: [gauge]}} = metrics["runner_gauge"]
      assert gauge.value == {:as_double, 1.5}
      assert attributes(gauge) == %{"tag" => "value"}

      assert {:sum, %{data_points: [counter]} = sum} = metrics["runner_counter"]
      assert sum.aggregation_temporality == :AGGREGATION_TEMPORALITY_DELTA
      refute sum.is_monotonic
      assert counter.value == {:as_double, 2.0}
      assert attributes(counter) == %{"tag" => "value"}

      assert {:histogram, %{data_points: [distribution]} = histogram} =
               metrics["runner_distribution"]

      assert histogram.aggregation_temporality == :AGGREGATION_TEMPORALITY_DELTA
      assert distribution.count == 1
      assert distribution.sum == 0.25
      assert attributes(distribution) == %{"tag" => "value"}
    end
  end
end
