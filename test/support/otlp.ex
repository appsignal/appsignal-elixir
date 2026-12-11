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

  @doc "The attributes of the first resource in the trace, metric or log export `requests`."
  def resource([request | _]) do
    [%{resource: resource} | _] = resources(request)
    attributes(resource)
  end

  defp resources(%{resource_spans: resources}), do: resources
  defp resources(%{resource_metrics: resources}), do: resources
  defp resources(%{resource_logs: resources}), do: resources

  @doc "The attributes of a resource or data point, by key."
  def attributes(%{attributes: attributes}) do
    Map.new(attributes, fn %{key: key, value: %{value: {_type, value}}} -> {key, value} end)
  end
end
