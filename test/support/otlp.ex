defmodule AppsignalTest.OTLP do
  @moduledoc """
  Reads OTLP export requests, decoded into maps by the protobuf modules
  opentelemetry_exporter ships.
  """

  @doc "The spans in the trace export `requests`, in order."
  def spans(requests) do
    for %{resource_spans: resource_spans} <- requests,
        %{scope_spans: scope_spans} <- resource_spans,
        %{spans: spans} <- scope_spans,
        span <- spans,
        do: span
  end

  @doc "The log records in the log export `requests`, in order."
  def logs(requests) do
    for %{resource_logs: resource_logs} <- requests,
        %{scope_logs: scope_logs} <- resource_logs,
        %{log_records: records} <- scope_logs,
        record <- records,
        do: record
  end

  @doc """
  The attributes of the first resource in the trace, metric or log export
  `requests`, by key, as `{type, value}`. An array's value is the list of its
  elements, each as `{type, value}`.
  """
  def resource([request | _]) do
    [%{resource: %{attributes: attributes}} | _] = resources(request)
    Map.new(attributes, fn %{key: key, value: value} -> {key, typed_value(value)} end)
  end

  defp typed_value(%{value: {:array_value, %{values: values}}}) do
    {:array_value, Enum.map(values, &typed_value/1)}
  end

  defp typed_value(%{value: value}), do: value

  defp resources(%{resource_spans: resources}), do: resources
  defp resources(%{resource_metrics: resources}), do: resources
  defp resources(%{resource_logs: resources}), do: resources

  @doc """
  The metrics with data points in the metric export `requests`, in order, as
  `{name, {type, data}}`, such as
  `{"counter", {:sum, %{data_points: [%{value: {:as_double, 1.0}, ...}], ...}}}`.
  """
  def metrics(requests) do
    for %{resource_metrics: resource_metrics} <- requests,
        %{scope_metrics: scope_metrics} <- resource_metrics,
        %{metrics: metrics} <- scope_metrics,
        %{name: name, data: {_type, %{data_points: [_ | _]}} = data} <- metrics,
        do: {name, data}
  end

  @doc "The data points of a gauge or sum, as `{value, attributes}`."
  def points({type, %{data_points: points}}) when type in [:gauge, :sum] do
    for %{value: {_type, value}} = point <- points, do: {value, attributes(point)}
  end

  @doc """
  The data point of a gauge, sum or histogram, as `metrics/1` returns it,
  whose attributes are `attributes`, or nil.
  """
  def point({_type, %{data_points: points}}, attributes) do
    Enum.find(points, &(attributes(&1) == attributes))
  end

  @doc "The attributes of a resource, data point or log record, by key."
  def attributes(%{attributes: attributes}) do
    Map.new(attributes, fn %{key: key, value: %{value: {_type, value}}} -> {key, value} end)
  end
end
